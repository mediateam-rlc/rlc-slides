import PresenterCore
import SwiftUI

/// RLC: the header bar. ProPresenter-style quick buttons normally; MxU's own
/// mode switcher while Volunteer Mode is on (it's how volunteers leave it).
struct RLCHeaderBar: View {
    @Binding var modeRaw: String
    let model: AppModel
    let layout: PresentLayoutController?

    private var runOnly: Bool { layout?.runOnly ?? false }

    var body: some View {
        Group {
            if runOnly {
                ModeSwitcher(modeRaw: $modeRaw, layout: layout)
            } else {
                RLCToolbar(modeRaw: $modeRaw, model: model, layout: layout, store: .shared)
            }
        }
        .onChange(of: runOnly, initial: true) { _, locked in
            WorkspaceStore.shared.forcedLock = locked
        }
    }
}

struct RLCToolbar: View {
    @Binding var modeRaw: String
    let model: AppModel
    let layout: PresentLayoutController?
    let store: WorkspaceStore

    @AppStorage(WorkspaceStore.enabledKey) private var workspaceEnabled = true
    @AppStorage(VolunteerModeLogic.enabledKey) private var volunteerEnabled = false
    @Environment(\.openWindow) private var openWindow

    @State private var savingLayout = false
    @State private var layoutName = ""

    private var mode: AppMode { AppMode(rawValue: modeRaw) ?? .edit }

    private var editingSection: LibrarySection? {
        mode == .edit ? model.selectedSection : nil
    }

    var body: some View {
        HStack(spacing: 2) {
            item("Show", "play.fill", active: mode == .present) {
                modeRaw = AppMode.present.rawValue
            }
            item("Edit", "pencil", active: mode == .edit
                && editingSection != .themes && editingSection != .overlays) {
                openEditor()
            }
            separator
            item("Themes", "paintpalette", active: editingSection == .themes) {
                modeRaw = AppMode.edit.rawValue
                EditContext.themes.apply(to: model)
            }
            item("Overlays", "square.on.square", active: editingSection == .overlays) {
                modeRaw = AppMode.edit.rawValue
                EditContext.overlays.apply(to: model)
            }
            separator
            item("Screens", "rectangle.on.rectangle") {
                openWindow(id: "outputs")
            }
            item("Mixer", "slider.vertical.3") { open(.mixer) }
            item("Timers", "timer") { open(.timers) }
            separator
            layoutControls
            if volunteerEnabled {
                item("Volunteer", "person.badge.shield.checkmark") {
                    layout?.enterRunOnly()
                }
            }
        }
        .padding(.horizontal, 4)
        .alert("Save Layout", isPresented: $savingLayout) {
            TextField("Layout name", text: $layoutName)
            Button("Save") { store.saveCurrent(as: layoutName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves the current panel arrangement so you can switch back to it.")
        }
    }

    /// Edit from Show opens the editor on the slide last clicked (like
    /// ProPresenter); otherwise it just switches to Edit.
    private func openEditor() {
        if mode == .present, let presentation = PresentFocus.shared.presentationID {
            model.openInEditor(entryID: presentation, slideID: PresentFocus.shared.slideID)
        } else if mode == .edit, editingSection == .themes || editingSection == .overlays {
            EditContext.slides.apply(to: model)
        }
        modeRaw = AppMode.edit.rawValue
    }

    /// In the panel workspace, bring the panel's tab forward; otherwise open
    /// MxU's module window for it.
    private func open(_ panel: WorkspacePanel) {
        if workspaceEnabled, mode == .present, store.reveal(panel) { return }
        if let module = panel.module {
            openWindow(id: "module", value: module)
        }
    }

    private var separator: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1, height: 26)
            .padding(.horizontal, 6)
    }

    private func label(_ title: String, _ symbol: String, active: Bool) -> some View {
        VStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(height: 17)
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
        }
        .frame(minWidth: 50)
        .padding(.horizontal, 4)
        .frame(height: 40)
        .foregroundStyle(active ? Color.accentColor : Color.primary.opacity(0.85))
        .background(
            active ? Color.primary.opacity(0.10) : Color.clear,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .contentShape(Rectangle())
    }

    private func item(
        _ title: String, _ symbol: String, active: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            label(title, symbol, active: active)
        }
        .buttonStyle(.plain)
        .help(title)
    }

    /// Locked (normal): one padlock button. Unlocked: panels can be dragged,
    /// and the layout tools appear: load, save as, reset, done.
    @ViewBuilder
    private var layoutControls: some View {
        if store.arranging {
            layoutsMenu
            item("Save As", "square.and.arrow.down") {
                layoutName = ""
                savingLayout = true
            }
            item("Reset", "arrow.counterclockwise") {
                store.resetCurrentToProPresenter()
            }
            item("Done", "lock.open.fill", active: true) {
                store.arranging = false
            }
        } else {
            item("Layout", "lock") {
                if mode != .present { modeRaw = AppMode.present.rawValue }
                workspaceEnabled = true
                store.arranging = true
            }
            .help("Unlock to move panels, save a layout, or load one")
        }
    }

    private var layoutsMenu: some View {
        Menu {
            Section("Load Layout") {
                ForEach(store.layouts, id: \.name) { saved in
                    Toggle(saved.name, isOn: Binding(
                        get: { store.currentName == saved.name },
                        set: { _ in store.switchTo(saved.name) }
                    ))
                }
            }
            let deletable = store.layouts.filter { $0.name != WorkspaceLayout.proPresenterName }
            if !deletable.isEmpty {
                Menu("Delete Layout") {
                    ForEach(deletable, id: \.name) { saved in
                        Button(saved.name) { store.deleteLayout(saved.name) }
                    }
                }
            }
            Divider()
            Menu("Panels") {
                ForEach(WorkspacePanel.allCases) { panel in
                    Toggle(panel.title, isOn: Binding(
                        get: { store.isVisible(panel) },
                        set: { on in
                            if on { store.show(panel) } else { store.close(panel) }
                        }
                    ))
                }
            }
            Divider()
            Toggle("Movable Panels in Show Mode", isOn: $workspaceEnabled)
        } label: {
            label("Layouts", "rectangle.3.group", active: false)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Load, delete, or show/hide panels")
    }
}
