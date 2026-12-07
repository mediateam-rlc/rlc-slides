import AppKit
import SwiftUI
import UniformTypeIdentifiers

// RLC: the docking workspace views. A layout tree (WorkspaceModel) rendered as
// resizable splits of tab groups. Drag a tab onto another group's centre to
// stack it as a tab, or onto an edge to split beside it.

/// Supplies the view for each panel. Built by the shell, which owns the state
/// the panels need (selection, focus scroll, service picker, …).
typealias WorkspacePanelContent = @MainActor (WorkspacePanel) -> AnyView

struct DockWorkspaceView: View {
    let store: WorkspaceStore
    let content: WorkspacePanelContent

    var body: some View {
        DockNodeView(node: store.root, store: store, content: content)
            .padding(CornerStandard.panelInset)
    }
}

struct DockNodeView: View {
    let node: DockNode
    let store: WorkspaceStore
    let content: WorkspacePanelContent

    var body: some View {
        switch node {
        case .tabs(let tabs):
            DockTabGroupView(tabs: tabs, store: store, content: content)
        case .split(let split):
            DockSplitView(split: split, store: store, content: content)
        }
    }
}

// MARK: - Splits

struct DockSplitView: View {
    let split: DockSplit
    let store: WorkspaceStore
    let content: WorkspacePanelContent

    @State private var draft: [Double]?
    @State private var dragStart: [Double]?

    static let gap: CGFloat = 6
    static let minimumPane: CGFloat = 90

    var body: some View {
        GeometryReader { geo in
            let count = split.children.count
            let length: CGFloat = split.vertical ? geo.size.height : geo.size.width
            let total: CGFloat = max(length - Self.gap * CGFloat(max(count - 1, 0)), 1)
            let fractions: [Double] = draft ?? split.fractions
            let stack: AnyLayout = split.vertical
                ? AnyLayout(VStackLayout(spacing: 0))
                : AnyLayout(HStackLayout(spacing: 0))
            stack {
                ForEach(Array(split.children.enumerated()), id: \.element.id) { index, child in
                    let share: Double = index < fractions.count ? fractions[index] : 0
                    let size: CGFloat = max(total * CGFloat(share), 1)
                    AnyView(DockNodeView(node: child, store: store, content: content))
                        .frame(
                            width: split.vertical ? nil : size,
                            height: split.vertical ? size : nil
                        )
                    if index < count - 1 {
                        divider(after: index, total: total)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    private func divider(after index: Int, total: CGFloat) -> some View {
        let vertical = split.vertical
        return Rectangle()
            .fill(Color.clear)
            .frame(width: vertical ? nil : Self.gap, height: vertical ? Self.gap : nil)
            .contentShape(Rectangle())
            .onHover { inside in
                guard !store.isLocked else { return }
                if inside {
                    (vertical ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).push()
                } else {
                    NSCursor.pop()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        guard !store.isLocked else { return }
                        let start = dragStart ?? split.fractions
                        if dragStart == nil { dragStart = start }
                        guard index + 1 < start.count else { return }
                        let moved: CGFloat = vertical ? value.translation.height : value.translation.width
                        let delta = Double(moved / total)
                        let pair = start[index] + start[index + 1]
                        let minimum = Double(Self.minimumPane / total)
                        let upper = max(pair - minimum, minimum)
                        let first = min(max(start[index] + delta, minimum), upper)
                        var next = start
                        next[index] = first
                        next[index + 1] = pair - first
                        draft = next
                    }
                    .onEnded { _ in
                        if let draft { store.setFractions(draft, in: split.id) }
                        draft = nil
                        dragStart = nil
                    }
            )
    }
}

// MARK: - Tab groups

struct DockTabGroupView: View {
    let tabs: DockTabs
    let store: WorkspaceStore
    let content: WorkspacePanelContent

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider()
            if let shown = tabs.shown {
                content(shown)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            } else {
                Color.clear
            }
        }
        .floatingPanel()
        .clipShape(RoundedRectangle.standard(CornerStandard.panel))
        .overlay {
            if store.arranging {
                RoundedRectangle.standard(CornerStandard.panel)
                    .strokeBorder(Color.accentColor.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if store.draggingPanel != nil {
                DockDropOverlay(tabsID: tabs.id, store: store)
            }
        }
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(tabs.panels) { panel in
                    tab(panel)
                }
            }
            .padding(.horizontal, 6)
        }
        .frame(height: 30)
    }

    private func tab(_ panel: WorkspacePanel) -> some View {
        let selected = tabs.shown == panel
        return HStack(spacing: 5) {
            Image(systemName: panel.systemImage)
                .font(.system(size: 10, weight: .medium))
            Text(panel.title)
                .font(.caption.weight(selected ? .semibold : .regular))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(
            selected ? Color.primary.opacity(0.10) : Color.clear,
            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
        )
        .foregroundStyle(selected ? Color.primary : Color.secondary)
        .contentShape(Rectangle())
        .onTapGesture { store.select(panel, in: tabs.id) }
        .modifier(PanelDragSource(panel: panel, store: store))
        .contextMenu {
            if panel.canFloat {
                Button("Open in Separate Window") {
                    if store.float(panel) {
                        openWindow(id: "dockPanel", value: panel.rawValue)
                    }
                }
                .disabled(store.isLocked)
            }
            Button("Close Panel") { store.close(panel) }
                .disabled(store.isLocked)
        }
        .help(store.isLocked
            ? panel.title
            : "\(panel.title) — drag to move, right-click for more")
    }
}

/// Makes a tab draggable unless the layout is locked.
private struct PanelDragSource: ViewModifier {
    let panel: WorkspacePanel
    let store: WorkspaceStore

    @ViewBuilder
    func body(content: Content) -> some View {
        if store.isLocked {
            content
        } else {
            content.onDrag { [store, panel] in
                MainActor.assumeIsolated { store.beginDrag(panel) }
                return NSItemProvider(object: (PanelDragPayload.prefix + panel.rawValue) as NSString)
            }
        }
    }
}

enum PanelDragPayload {
    static let prefix = "rlc-workspace-panel:"

    static func panel(from text: String) -> WorkspacePanel? {
        guard text.hasPrefix(prefix) else { return nil }
        return WorkspacePanel(rawValue: String(text.dropFirst(prefix.count)))
    }

    static let types: [UTType] = [.utf8PlainText, .plainText]
}

// MARK: - Drop targets

/// Covers a tab group while a panel is being dragged and shows where it would land.
private struct DockDropOverlay: View {
    let tabsID: UUID
    let store: WorkspaceStore

    @State private var zone: DockZone?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.001)
                if let zone {
                    let rect = Self.rect(for: zone, in: geo.size)
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.accentColor.opacity(0.22))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.accentColor, lineWidth: 2)
                        )
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                }
            }
            .contentShape(Rectangle())
            .onDrop(
                of: PanelDragPayload.types,
                delegate: PanelDropDelegate(
                    size: geo.size,
                    zone: $zone,
                    onDrop: { [store, tabsID] panel, zone in
                        store.move(panel, to: tabsID, zone: zone)
                        store.draggingPanel = nil
                    }
                )
            )
        }
    }

    static func rect(for zone: DockZone, in size: CGSize) -> CGRect {
        let inset: CGFloat = 6
        let w = size.width, h = size.height
        switch zone {
        case .center: return CGRect(x: inset, y: inset, width: w - inset * 2, height: h - inset * 2)
        case .left: return CGRect(x: inset, y: inset, width: w * 0.4, height: h - inset * 2)
        case .right: return CGRect(x: w * 0.6 - inset, y: inset, width: w * 0.4, height: h - inset * 2)
        case .top: return CGRect(x: inset, y: inset, width: w - inset * 2, height: h * 0.4)
        case .bottom: return CGRect(x: inset, y: h * 0.6 - inset, width: w - inset * 2, height: h * 0.4)
        }
    }
}

private struct PanelDropDelegate: DropDelegate {
    let size: CGSize
    @Binding var zone: DockZone?
    let onDrop: @MainActor @Sendable (WorkspacePanel, DockZone) -> Void

    static func zone(for point: CGPoint, in size: CGSize) -> DockZone {
        guard size.width > 0, size.height > 0 else { return .center }
        let x = point.x / size.width
        let y = point.y / size.height
        let distances: [(DockZone, CGFloat)] = [(.left, x), (.right, 1 - x), (.top, y), (.bottom, 1 - y)]
        guard let nearest = distances.min(by: { $0.1 < $1.1 }) else { return .center }
        return nearest.1 < 0.25 ? nearest.0 : .center
    }

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: PanelDragPayload.types)
    }

    func dropEntered(info: DropInfo) {
        zone = Self.zone(for: info.location, in: size)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        zone = Self.zone(for: info.location, in: size)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        zone = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        let target = Self.zone(for: info.location, in: size)
        zone = nil
        guard let provider = info.itemProviders(for: PanelDragPayload.types).first else { return false }
        let deliver = onDrop
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let text = object as? NSString,
                  let panel = PanelDragPayload.panel(from: text as String)
            else { return }
            Task { @MainActor in deliver(panel, target) }
        }
        return true
    }
}

// MARK: - Module panels

/// One MxU service-controls module (timers, messages, mixer, …) as a panel.
struct WorkspaceModuleContent: View {
    let module: ServiceControlsModule
    let model: AppModel
    let controls: ServiceControls?
    let presets: OutputPresetsController?
    let layout: PresentLayoutController?

    @State private var viewportHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let allowed = layout?.volunteerModules, !allowed.contains(module) {
                    Text("\(module.title) is hidden in Volunteer Mode.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                } else if let controls {
                    switch module {
                    case .audio: AudioModule(model: model, controls: controls)
                    case .mixer: AudioMixerModule(model: model, controls: controls)
                    case .timers: TimersModule(model: model, controls: controls)
                    case .tracking: ServiceTrackingModule(model: model, controls: controls)
                    case .alerts: AlertsModule(model: model, controls: controls)
                    case .combos: ActionCombosModule(model: model, controls: controls)
                    case .confidence: ConfidenceModule(model: model, controls: controls)
                    case .outputs: OutputsModule(model: model, controls: controls, presets: presets)
                    case .timecode: TimecodeModule(model: model, controls: controls)
                    }
                }
            }
            .padding(12)
        }
        .scrollContentBackground(.hidden)
        .background(GeometryReader { proxy in
            Color.clear.preference(key: ModuleViewportHeightKey.self, value: proxy.size.height)
        })
        .onPreferenceChange(ModuleViewportHeightKey.self) { viewportHeight = $0 }
        .environment(\.moduleViewportHeight, viewportHeight)
        .environment(\.moduleCompact, false)
        .environment(\.runOnly, layout?.runOnly ?? false)
    }
}

// MARK: - Floating windows

/// A panel shown in its own window. Closing the window docks it again.
struct FloatingWorkspacePanelWindow: View {
    let panel: WorkspacePanel
    let model: AppModel
    let render: RenderContext?
    let controls: ServiceControls?
    let presets: OutputPresetsController?
    let layout: PresentLayoutController?

    @AppStorage("app.appearance") private var appearanceRaw = AppAppearance.dark.rawValue
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        content
            .frame(minWidth: 280, minHeight: 240)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.basePlane)
            .environment(\.runOnly, layout?.runOnly ?? false)
            .focusedSceneValue(\.serviceControls, controls)
            .background(NonRestorableWindow())
            .navigationTitle(panel.title)
            .preferredColorScheme((AppAppearance(rawValue: appearanceRaw) ?? .dark).colorScheme)
            .onAppear {
                let store = WorkspaceStore.shared
                // A window that opened without going through "Open in Separate
                // Window" (e.g. reopened by the system) takes the panel out of the dock.
                if !store.floating.contains(panel), !store.float(panel) {
                    dismiss()
                }
            }
            .onDisappear {
                WorkspaceStore.shared.floatingWindowClosed(panel)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch panel {
        case .library:
            LibrarySidebar(model: model, render: render, layout: layout, controls: controls)
        case .output:
            LivePanel(model: model, render: render, controls: controls, layout: layout)
        case .controls:
            ServiceControlsPanel(model: model, controls: controls, presets: presets, layout: layout)
        case .slides, .playlist:
            Text("\(panel.title) stays in the main window.")
                .foregroundStyle(.secondary)
        default:
            if let module = panel.module {
                WorkspaceModuleContent(
                    module: module, model: model, controls: controls,
                    presets: presets, layout: layout
                )
            }
        }
    }
}
