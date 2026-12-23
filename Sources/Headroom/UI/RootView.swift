import AppKit
import SwiftUI

struct RootView: View {
    @State private var model = AppModel.shared
    /// How much of the map's top the toolbar covers: the window's top inset, none with the toolbar hidden.
    @State private var toolbarHeight: CGFloat = 0
    /// How wide the window is, map and inspector.
    @State private var windowWidth: CGFloat = 0
    @Environment(\.openWindow) private var openWindow

    /// The narrowest the map gets beside the inspector: the toolbar over it holds back and forward, the two switches in
    /// its middle, Sort By and Scan Again; the row along its bottom, in Backup, two drive selectors and the path between.
    static let mapMinWidth: CGFloat = 800
    /// The narrowest the inspector gets.
    static let inspectorMinWidth: CGFloat = 340
    private static let inspectorMaxWidth: CGFloat = 520

    /// The widest the inspector may be in a window this wide: what the narrowest map leaves. Without it, a window narrowed
    /// past the two kept the inspector as wide as it was, and the content, wider than the window, lost its edges.
    static func inspectorWidest(in window: CGFloat) -> CGFloat {
        window == 0 ? inspectorMaxWidth : min(max(window - mapMinWidth, inspectorMinWidth), inspectorMaxWidth)
    }

    /// The narrowest the window gets: with the inspector closed, the map and, at the toolbar's end, the inspector's button
    /// and search; with it open, the narrowest map beside the narrowest inspector, or the screen's width on a screen less
    /// wide than that.
    static func windowMinWidth(panelOpen: Bool) -> CGFloat {
        panelOpen ? min(mapMinWidth + inspectorMinWidth, NSScreen.main?.visibleFrame.width ?? .infinity) : 860
    }

    var body: some View {
        GeometryReader { geometry in
            // The inspector has a column of its own, so all of this is the map's.
            let ring = RingGeometry.make(size: geometry.size, toolbar: toolbarHeight)
            ZStack(alignment: .topLeading) {
                MapView(model: model)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    // The ring has the keyboard from the start and shows that by what's lit, not with a ring of its own around
                    // the whole map. Everything else shows its focus as usual, as with Full Keyboard Access.
                    .focusEffectDisabled()
                RingPlace(center: ring.center, radius: ring.radius, size: geometry.size, engine: model.engine, view: { model.mapView })

                LabelsLayer(model: model, ring: ring)
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)

                CenterIsland(model: model)
                    .frame(width: CenterIsland.diameter(in: ring), height: CenterIsland.diameter(in: ring))
                    .position(ring.center)
                    .allowsHitTesting(false)

                BottomArea(model: model, ring: ring)
                    .frame(width: ring.mapWidth, height: geometry.size.height, alignment: .bottom)

                AgentQuestion()
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .onChange(of: ring, initial: true) { _, new in model.setRing(new) }
        }
        // The map goes on under the toolbar, which has no background of its own over it. Under the toolbar means below
        // the window's top inset, which the map itself ignores, so it's read out here.
        .ignoresSafeArea(.container, edges: .top)
        .onGeometryChange(for: CGFloat.self, of: { $0.safeAreaInsets.top }) { _, top in toolbarHeight = top }
        .background(Palette.window)
        // The inspector can't be dragged wider than leaves the map this much.
        .frame(minWidth: Self.mapMinWidth)
        // The window is named for where you are, in the Window menu and Mission Control, but the name isn't shown: the
        // disk selector and the path bar say it.
        .navigationTitle(title)
        .toolbar(removing: .title)
        .toolbar { MainToolbar(model: model) }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        // The search field, on an empty view of its own: see `SearchField`.
        .background { Color.clear.modifier(SearchField(model: model)) }
        .inspector(isPresented: Binding(get: { model.panelOpen }, set: { model.showPanel($0) })) {
            SidePanel(model: model)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { _, width in model.noteInspectorWidth(width) }
                // From 340 to 520 points wide, opening as wide as you left it. On the inspector's content, or SwiftUI doesn't
                // see it and the inspector is its own default 270 points wide.
                .inspectorColumnWidth(
                    min: Self.inspectorMinWidth, ideal: min(AppModel.savedInspectorWidth, Self.inspectorWidest(in: windowWidth)),
                    max: Self.inspectorWidest(in: windowWidth)
                )
                .toolbar {
                    // Just before the search field, whether the inspector is open or not, as in Apple's apps.
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            model.showPanel(!model.panelOpen)
                        } label: {
                            Label(model.panelOpen ? UIText.Toolbar.hideInspector : UIText.Toolbar.showInspector, systemImage: "sidebar.trailing")
                        }
                        .help(model.panelOpen ? UIText.Toolbar.hideInspector : UIText.Toolbar.showInspector)
                    }
                }
        }
        // The window's narrowest, the outermost width it's given, or macOS doesn't see it. With the inspector open neither
        // the map nor the inspector is squeezed: opening it in a narrower window widens the window (`showPanel`).
        .frame(minWidth: Self.windowMinWidth(panelOpen: model.panelOpen))
        .background { Color.clear.onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { _, width in windowWidth = width } }
        // With Reduce Motion, nothing springs past where it's going, and everything is quick.
        .transaction { transaction in
            if transaction.animation != nil, Motion.isReduced { transaction.animation = .easeInOut(duration: 0.2) }
        }
        .preferredColorScheme(.dark)
        .alert(
            UIText.Messages.inUse(model.busyToSend?.title),
            isPresented: Binding(get: { model.busyToSend != nil }, set: { if !$0 { model.busyToSend = nil } }), presenting: model.busyToSend
        ) { busy in
            Button(UIText.Messages.moveToTrashAnyway, role: .destructive) { model.sendAnyway(busy) }
            Button(UIText.Messages.inUseCancel, role: .cancel) {}
        } message: { busy in
            Text(UIText.Messages.inUseMessage(busy.why))
        }
        .alert(
            UIText.Messages.removeNotesTitle(model.notesAskedAbout),
            isPresented: Binding(get: { model.asksRemoveNotes }, set: { model.asksRemoveNotes = $0 })
        ) {
            Button(UIText.Messages.removeNotes, role: .destructive) { model.removeNotes() }
            Button(UIText.Messages.removeNotesCancel, role: .cancel) {}
        } message: {
            Text(UIText.Messages.removeNotesMessage)
        }
        .onAppear { model.start() }
        // A new version found at launch brings its window forward, and so does a launch without Full Disk Access.
        .onChange(of: Updater.shared.windowRequests) { openWindow(id: "update") }
        .onChange(of: model.accessGuideRequests) { openWindow(id: "access") }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.didBecomeActive()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            model.volumesChanged()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            model.volumesChanged()
        }
    }

    /// Where you are, as a Finder window says it: the folder you're in, the path bar's last step, or the disk itself.
    private var title: String {
        model.pathSteps.last?.name ?? model.volume?.shownName ?? UIText.Shared.appName
    }
}

/// The toolbar's search field, and what typing in it does. It goes on an empty view behind the window's, not on the
/// window's own: SwiftUI keeps a search's state in the environment of everything under the field, so on the whole window
/// each key made the toolbar's buttons again, laid the toolbar out, and updated the map, the middle and the path bar.
/// And it's a modifier of its own because whatever reads the search text is worked out again on every key: here that's
/// this alone, not `RootView`. The field is the same one, in the same place in the toolbar.
private struct SearchField: ViewModifier {
    @Bindable var model: AppModel

    func body(content: Content) -> some View {
        content
            .searchable(text: $model.searchText, isPresented: $model.searchActive, placement: .toolbar, prompt: UIText.Toolbar.search)
            .onChange(of: model.searchText) { _, text in
                model.runSearch(typed: true)
                // What's found is listed in the inspector.
                if !text.isEmpty { model.showPanel(true) }
            }
            // Done searching: the keyboard goes back to the map, so Esc and Space work on it again.
            .onChange(of: model.searchActive) { _, active in
                if !active { model.mapView?.window?.makeFirstResponder(model.mapView) }
            }
    }
}
