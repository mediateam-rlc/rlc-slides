import Foundation

// RLC: the movable panel workspace (Photoshop-style docking, ProPresenter-style default).
//
// A layout is a tree. Leaves are tab groups (one or more panels shown as tabs);
// branches are splits that lay their children out side by side or stacked, each
// child taking a fraction of the space. Moving a panel = removing it from the
// tree and inserting it next to / into another tab group.

/// Every box the workspace can show.
enum WorkspacePanel: String, Codable, CaseIterable, Identifiable, Sendable {
    case library
    case playlist
    case slides
    case output
    case controls
    case timers
    case messages
    case music
    case mixer
    case macros
    case tracking
    case stage
    case screens
    case timecode

    var id: String { rawValue }

    var title: String {
        switch self {
        case .library: "Library"
        case .playlist: "Playlist"
        case .slides: "Slides"
        case .output: "Output Preview"
        case .controls: "Service Controls"
        case .timers: "Timers"
        case .messages: "Messages"
        case .music: "Music"
        case .mixer: "Mixer"
        case .macros: "Macros"
        case .tracking: "Service Tracking"
        case .stage: "Stage"
        case .screens: "Screens"
        case .timecode: "Timecode"
        }
    }

    var systemImage: String {
        switch self {
        case .library: "books.vertical"
        case .playlist: "list.bullet.rectangle"
        case .slides: "square.grid.3x2"
        case .output: "play.rectangle"
        case .controls: "slider.horizontal.3"
        case .timers: "timer"
        case .messages: "text.bubble"
        case .music: "music.note"
        case .mixer: "slider.vertical.3"
        case .macros: "square.stack.3d.up"
        case .tracking: "clock.arrow.circlepath"
        case .stage: "person.wave.2"
        case .screens: "rectangle.on.rectangle"
        case .timecode: "metronome"
        }
    }

    /// The MxU service-controls module this panel shows, if it's one of those.
    var module: ServiceControlsModule? {
        switch self {
        case .timers: .timers
        case .messages: .alerts
        case .music: .audio
        case .mixer: .mixer
        case .macros: .combos
        case .tracking: .tracking
        case .stage: .confidence
        case .screens: .outputs
        case .timecode: .timecode
        default: nil
        }
    }

    /// Whether the panel can live in its own floating window. The slide grid and
    /// playlist depend on the main window's selection state, so they stay docked.
    var canFloat: Bool {
        switch self {
        case .slides, .playlist: false
        default: true
        }
    }
}

/// Where a dragged panel lands relative to a tab group.
enum DockZone: String, Sendable {
    case center, left, right, top, bottom
}

struct DockTabs: Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var panels: [WorkspacePanel]
    var selected: WorkspacePanel?

    var shown: WorkspacePanel? {
        if let selected, panels.contains(selected) { return selected }
        return panels.first
    }
}

struct DockSplit: Codable, Equatable, Sendable {
    var id: UUID = UUID()
    /// true: children stacked top to bottom; false: side by side.
    var vertical: Bool
    var children: [DockNode]
    var fractions: [Double]
}

indirect enum DockNode: Codable, Equatable, Sendable {
    case tabs(DockTabs)
    case split(DockSplit)

    var id: UUID {
        switch self {
        case .tabs(let tabs): tabs.id
        case .split(let split): split.id
        }
    }

    var allPanels: [WorkspacePanel] {
        switch self {
        case .tabs(let tabs): tabs.panels
        case .split(let split): split.children.flatMap(\.allPanels)
        }
    }

    func contains(_ panel: WorkspacePanel) -> Bool {
        allPanels.contains(panel)
    }

    /// The tab group holding the most space-hungry spot: used when a panel has
    /// no obvious home (re-docking a closed floating window, "Show panel").
    var firstTabsID: UUID? {
        switch self {
        case .tabs(let tabs): tabs.id
        case .split(let split): split.children.lazy.compactMap(\.firstTabsID).first
        }
    }

    /// The last tab group in reading order (bottom-right corner in the default layout).
    var lastTabsID: UUID? {
        switch self {
        case .tabs(let tabs): tabs.id
        case .split(let split): split.children.reversed().lazy.compactMap(\.lastTabsID).first
        }
    }

    // MARK: Editing

    /// Removes `panel` everywhere. Empty tab groups disappear and a split left
    /// with one child is replaced by that child. Returns nil if nothing is left.
    func removing(_ panel: WorkspacePanel) -> DockNode? {
        switch self {
        case .tabs(var tabs):
            tabs.panels.removeAll { $0 == panel }
            if tabs.panels.isEmpty { return nil }
            if tabs.selected == panel { tabs.selected = tabs.panels.first }
            return .tabs(tabs)
        case .split(var split):
            var children: [DockNode] = []
            var fractions: [Double] = []
            for (index, child) in split.children.enumerated() {
                if let kept = child.removing(panel) {
                    children.append(kept)
                    fractions.append(index < split.fractions.count ? split.fractions[index] : 1)
                }
            }
            if children.isEmpty { return nil }
            if children.count == 1 { return children[0] }
            split.children = children
            split.fractions = Self.normalized(fractions)
            return .split(split)
        }
    }

    /// Puts `panel` into or beside the tab group `target`.
    func inserting(_ panel: WorkspacePanel, at target: UUID, zone: DockZone) -> DockNode {
        switch self {
        case .tabs(var tabs):
            guard tabs.id == target else { return self }
            if zone == .center {
                if !tabs.panels.contains(panel) { tabs.panels.append(panel) }
                tabs.selected = panel
                return .tabs(tabs)
            }
            let newTabs = DockNode.tabs(DockTabs(panels: [panel], selected: panel))
            let vertical = zone == .top || zone == .bottom
            let first = zone == .left || zone == .top
            return .split(DockSplit(
                vertical: vertical,
                children: first ? [newTabs, self] : [self, newTabs],
                fractions: first ? [0.35, 0.65] : [0.65, 0.35]
            ))
        case .split(var split):
            // A new side-by-side neighbour inside a split of the same direction
            // joins that split instead of nesting another one.
            if zone != .center,
               let index = split.children.firstIndex(where: {
                   if case .tabs(let tabs) = $0 { return tabs.id == target }
                   return false
               }),
               split.vertical == (zone == .top || zone == .bottom) {
                let newTabs = DockNode.tabs(DockTabs(panels: [panel], selected: panel))
                let insertAt = (zone == .left || zone == .top) ? index : index + 1
                let share = split.fractions[index] / 2
                split.fractions[index] = share
                split.children.insert(newTabs, at: insertAt)
                split.fractions.insert(share, at: insertAt)
                split.fractions = Self.normalized(split.fractions)
                return .split(split)
            }
            split.children = split.children.map { $0.inserting(panel, at: target, zone: zone) }
            return .split(split)
        }
    }

    /// Moves `panel` from wherever it is to `target`/`zone`.
    func moving(_ panel: WorkspacePanel, to target: UUID, zone: DockZone) -> DockNode {
        // Dropping a group's only panel onto itself changes nothing.
        if case .tabs(let tabs) = find(target), tabs.panels == [panel] { return self }
        guard let without = removing(panel) else {
            return .tabs(DockTabs(panels: [panel], selected: panel))
        }
        // The target may have been collapsed away by the removal (it was the
        // panel's own group); fall back to the first group.
        let destination = without.find(target) != nil ? target : (without.firstTabsID ?? target)
        return without.inserting(panel, at: destination, zone: without.find(target) != nil ? zone : .center)
    }

    /// Adds `panel` if it isn't already in the layout.
    func adding(_ panel: WorkspacePanel, near target: UUID? = nil) -> DockNode {
        guard !contains(panel) else { return self }
        guard let target = target ?? lastTabsID else { return self }
        return inserting(panel, at: target, zone: .center)
    }

    /// The tab group that holds `panel`, if it's docked.
    func tabsID(containing panel: WorkspacePanel) -> UUID? {
        switch self {
        case .tabs(let tabs): tabs.panels.contains(panel) ? tabs.id : nil
        case .split(let split): split.children.lazy.compactMap { $0.tabsID(containing: panel) }.first
        }
    }

    func find(_ id: UUID) -> DockNode? {
        if self.id == id { return self }
        if case .split(let split) = self {
            for child in split.children {
                if let hit = child.find(id) { return hit }
            }
        }
        return nil
    }

    func selecting(_ panel: WorkspacePanel, in target: UUID) -> DockNode {
        switch self {
        case .tabs(var tabs):
            guard tabs.id == target else { return self }
            tabs.selected = panel
            return .tabs(tabs)
        case .split(var split):
            split.children = split.children.map { $0.selecting(panel, in: target) }
            return .split(split)
        }
    }

    func settingFractions(_ fractions: [Double], in target: UUID) -> DockNode {
        switch self {
        case .tabs:
            return self
        case .split(var split):
            if split.id == target, fractions.count == split.children.count {
                split.fractions = Self.normalized(fractions)
                return .split(split)
            }
            split.children = split.children.map { $0.settingFractions(fractions, in: target) }
            return .split(split)
        }
    }

    static func normalized(_ fractions: [Double]) -> [Double] {
        let clamped = fractions.map { $0.isFinite ? max($0, 0.0001) : 1 }
        let total = clamped.reduce(0, +)
        guard total > 0 else { return Array(repeating: 1 / Double(max(fractions.count, 1)), count: fractions.count) }
        return clamped.map { $0 / total }
    }
}

/// A named arrangement the user can switch to.
struct WorkspaceLayout: Codable, Equatable, Sendable {
    var name: String
    var root: DockNode
    var locked: Bool = false
}

extension WorkspaceLayout {
    static let proPresenterName = "ProPresenter"

    /// Matches ProPresenter 7's Show view: library and playlist on the left,
    /// slides in the middle, output preview over a tabbed bin on the right.
    static var proPresenter: WorkspaceLayout {
        let left = DockNode.split(DockSplit(
            vertical: true,
            children: [
                .tabs(DockTabs(panels: [.playlist], selected: .playlist)),
                .tabs(DockTabs(panels: [.library], selected: .library)),
            ],
            fractions: [0.4, 0.6]
        ))
        let center = DockNode.tabs(DockTabs(panels: [.slides], selected: .slides))
        let right = DockNode.split(DockSplit(
            vertical: true,
            children: [
                .tabs(DockTabs(panels: [.output], selected: .output)),
                .tabs(DockTabs(
                    panels: [.timers, .messages, .music, .macros, .mixer],
                    selected: .timers
                )),
            ],
            fractions: [0.42, 0.58]
        ))
        return WorkspaceLayout(
            name: proPresenterName,
            root: .split(DockSplit(
                vertical: false,
                children: [left, center, right],
                fractions: [0.2, 0.56, 0.24]
            ))
        )
    }
}
