import AppKit
import Foundation
import Observation

/// RLC: holds the workspace layouts, the one in use, and in-flight drag state.
/// Layouts persist in UserDefaults as JSON.
@MainActor
@Observable
final class WorkspaceStore {
    static let shared = WorkspaceStore()

    static let enabledKey = "rlc.workspace.enabled"
    private static let layoutsKey = "rlc.workspace.layouts"
    private static let currentKey = "rlc.workspace.current"

    /// All saved layouts, ProPresenter first.
    private(set) var layouts: [WorkspaceLayout]
    private(set) var currentName: String

    /// Panels currently shown in their own windows (not in the docked tree).
    private(set) var floating: Set<WorkspacePanel> = []

    /// The panel being dragged by its tab, if any; drop targets show while set.
    var draggingPanel: WorkspacePanel?

    /// Volunteer mode forces the layout read-only regardless of the lock flag.
    var forcedLock = false {
        didSet { if forcedLock { arranging = false } }
    }

    /// Panels only move while the operator has unlocked the layout
    /// (toolbar padlock). Saving and loading layouts happens in this mode too.
    var arranging = false

    private init() {
        let defaults = UserDefaults.standard
        var loaded: [WorkspaceLayout] = []
        if let data = defaults.data(forKey: Self.layoutsKey),
           let decoded = try? JSONDecoder().decode([WorkspaceLayout].self, from: data) {
            loaded = decoded
        }
        if !loaded.contains(where: { $0.name == WorkspaceLayout.proPresenterName }) {
            loaded.insert(.proPresenter, at: 0)
        }
        layouts = loaded
        let saved = defaults.string(forKey: Self.currentKey) ?? WorkspaceLayout.proPresenterName
        currentName = loaded.contains(where: { $0.name == saved }) ? saved : WorkspaceLayout.proPresenterName
    }

    var current: WorkspaceLayout {
        layouts.first { $0.name == currentName } ?? .proPresenter
    }

    var root: DockNode { current.root }

    var isLocked: Bool { forcedLock || !arranging }

    // MARK: Layout edits (ignored while locked)

    func move(_ panel: WorkspacePanel, to target: UUID, zone: DockZone) {
        guard !isLocked else { return }
        if floating.contains(panel) {
            floating.remove(panel)
            update { $0.adding(panel, near: target).moving(panel, to: target, zone: zone) }
        } else {
            update { $0.moving(panel, to: target, zone: zone) }
        }
    }

    func select(_ panel: WorkspacePanel, in tabs: UUID) {
        // Switching tabs is allowed even when locked.
        update(force: true) { $0.selecting(panel, in: tabs) }
    }

    func setFractions(_ fractions: [Double], in split: UUID) {
        guard !isLocked else { return }
        update { $0.settingFractions(fractions, in: split) }
    }

    func close(_ panel: WorkspacePanel) {
        guard !isLocked else { return }
        let remaining = root.removing(panel)
        // Never close the last panel; an empty window helps nobody.
        guard remaining != nil else { return }
        update { $0.removing(panel) ?? $0 }
    }

    /// Shows a panel that isn't in the layout (from the Panels menu).
    func show(_ panel: WorkspacePanel) {
        guard !root.contains(panel), !floating.contains(panel) else { return }
        update(force: true) { $0.adding(panel) }
    }

    /// Brings a docked panel's tab to the front. Returns false if it isn't docked.
    @discardableResult
    func reveal(_ panel: WorkspacePanel) -> Bool {
        guard let tabs = root.tabsID(containing: panel) else { return false }
        select(panel, in: tabs)
        return true
    }

    func isVisible(_ panel: WorkspacePanel) -> Bool {
        root.contains(panel) || floating.contains(panel)
    }

    // MARK: Floating windows

    /// Takes a panel out of the docked layout so it can live in its own window.
    /// Returns false if it can't float or the layout is locked.
    @discardableResult
    func float(_ panel: WorkspacePanel) -> Bool {
        guard panel.canFloat, !isLocked else { return false }
        guard root.removing(panel) != nil else { return false }
        update { $0.removing(panel) ?? $0 }
        floating.insert(panel)
        return true
    }

    /// Called when a floating panel's window closes: put it back in the dock.
    func floatingWindowClosed(_ panel: WorkspacePanel) {
        guard floating.contains(panel) else { return }
        floating.remove(panel)
        update(force: true) { $0.adding(panel) }
    }

    // MARK: Layouts

    func switchTo(_ name: String) {
        guard layouts.contains(where: { $0.name == name }) else { return }
        currentName = name
        UserDefaults.standard.set(name, forKey: Self.currentKey)
    }

    /// Saves the current arrangement under a new (or existing) name and switches to it.
    func saveCurrent(as name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var copy = current
        copy.name = trimmed
        copy.locked = false
        if let index = layouts.firstIndex(where: { $0.name == trimmed }) {
            layouts[index] = copy
        } else {
            layouts.append(copy)
        }
        currentName = trimmed
        persist()
    }

    func setLocked(_ locked: Bool) {
        guard let index = layouts.firstIndex(where: { $0.name == currentName }) else { return }
        layouts[index].locked = locked
        persist()
    }

    /// Puts the current layout back to the ProPresenter arrangement
    /// (for the built-in layout) or deletes nothing and resets it to ProPresenter.
    func resetCurrentToProPresenter() {
        guard let index = layouts.firstIndex(where: { $0.name == currentName }) else { return }
        floating.removeAll()
        layouts[index].root = WorkspaceLayout.proPresenter.root
        persist()
    }

    func deleteLayout(_ name: String) {
        guard name != WorkspaceLayout.proPresenterName else { return }
        layouts.removeAll { $0.name == name }
        if currentName == name { switchTo(WorkspaceLayout.proPresenterName) }
        persist()
    }

    // MARK: Plumbing

    private func update(force: Bool = false, _ change: (DockNode) -> DockNode) {
        guard force || !isLocked else { return }
        guard let index = layouts.firstIndex(where: { $0.name == currentName }) else { return }
        let changed = change(layouts[index].root)
        guard changed != layouts[index].root else { return }
        layouts[index].root = changed
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(layouts) {
            UserDefaults.standard.set(data, forKey: Self.layoutsKey)
        }
        UserDefaults.standard.set(currentName, forKey: Self.currentKey)
    }

    // MARK: Drag tracking

    /// SwiftUI gives no callback when a drag is cancelled, so after a tab drag
    /// starts we watch for the mouse button to come back up and clear the
    /// drop targets shortly after (letting a real drop land first).
    func beginDrag(_ panel: WorkspacePanel) {
        draggingPanel = panel
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            while NSEvent.pressedMouseButtons & 1 != 0 {
                try? await Task.sleep(for: .milliseconds(100))
            }
            try? await Task.sleep(for: .milliseconds(300))
            if self?.draggingPanel == panel { self?.draggingPanel = nil }
        }
    }
}
