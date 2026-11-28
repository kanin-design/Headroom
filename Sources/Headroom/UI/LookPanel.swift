import AppKit
import SwiftUI

/// The card Shift-Space opens, as a window of its own. It floats over the map, moves wherever it's dragged, takes the size it's
/// given and opens there again next time. It never takes the keyboard from the main window, so Space, Esc and the arrows
/// work as before, and it's out of sight while you're in another app.
@MainActor
final class LookPanel: NSObject, NSWindowDelegate {
    static let shared = LookPanel()

    private(set) var window: NSPanel?
    /// How many times it has changed the window's shape, for a scripted check.
    private(set) var fits = 0
    private weak var model: AppModel?
    private var miniaturizing: Any?
    private static let autosaveName = "Look"

    func show(for model: AppModel) {
        self.model = model
        let panel = window ?? make(for: model)
        if window == nil {
            window = panel
            // Where you left it last time, or beside the piece the first time. A scripted check always starts beside it.
            let restored = AppModel.remembersWindow && panel.setFrameUsingName(Self.autosaveName) && isOnAScreen(panel.frame)
            // A frame saved before the card was kept on the screen may reach below it.
            panel.setFrame(restored ? Self.onScreen(panel.frame, panel.screen) : firstFrame(for: model), display: false)
            if AppModel.remembersWindow { panel.setFrameAutosaveName(Self.autosaveName) }
            watchMainWindow()
        }
        if !panel.isVisible { panel.orderFront(nil) }
        fit()
    }

    func hide() {
        window?.orderOut(nil)
    }

    private func make(for model: AppModel) -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 520),
            styleMask: [.titled, .fullSizeContentView, .resizable, .nonactivatingPanel, .utilityWindow],
            backing: .buffered, defer: true)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        for button: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] { panel.standardWindowButton(button)?.isHidden = true }
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.becomesKeyOnlyIfNeeded = true
        // A scripted check runs in the background, where a panel that hides with the app would never be seen.
        panel.hidesOnDeactivate = ScriptRunner.path == nil
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior = [.fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.minSize = NSSize(width: 360, height: 260)
        panel.delegate = self
        let host = NSHostingView(rootView: LookWindow(model: model))
        // Its size is set here, never by SwiftUI, so nothing animates the window's size behind its back.
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }

    /// The first time, beside the piece, on the side of the ring away from it.
    private func firstFrame(for model: AppModel) -> NSRect {
        let isFolder = model.look.flatMap { look in model.tree.map { LookContents.isFolder(look.node, in: $0) } } ?? false
        let width: CGFloat = isFolder ? 420 : 620, height: CGFloat = 520
        guard let main = model.mapView?.window else {
            let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            return NSRect(x: screen.midX - width / 2, y: screen.midY - height / 2, width: width, height: height)
        }
        let mapWidth = min(model.ring.mapWidth, main.frame.width)
        let onLeft = model.look?.onLeft ?? true
        let x = onLeft ? main.frame.minX + 16 : main.frame.minX + max(mapWidth - 16 - width, 16)
        return NSRect(x: x, y: main.frame.midY - height / 2 - 12, width: width, height: height)
    }

    private func isOnAScreen(_ frame: NSRect) -> Bool {
        NSScreen.screens.contains { $0.visibleFrame.intersects(frame.insetBy(dx: 40, dy: 40)) }
    }

    /// Moved up or down, as little as it takes, into the screen's room: never below the Dock or the screen's foot. Taller
    /// than the room, its top stays in it, where it's dragged by.
    private static func onScreen(_ frame: NSRect, _ screen: NSScreen?) -> NSRect {
        guard let room = (screen ?? NSScreen.main)?.visibleFrame else { return frame }
        var frame = frame
        if frame.minY < room.minY { frame.origin.y = room.minY }
        if frame.maxY > room.maxY { frame.origin.y = room.maxY - frame.height }
        return frame
    }

    /// Minimizing the main window puts the card away with it: whichever window that is now, as it's made again when it's
    /// closed and opened again.
    private func watchMainWindow() {
        guard miniaturizing == nil else { return }
        miniaturizing = NotificationCenter.default.addObserver(forName: NSWindow.willMiniaturizeNotification, object: nil, queue: .main) { note in
            let minimized = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let model = LookPanel.shared.model, let main = model.mapView?.window, minimized == ObjectIdentifier(main) else { return }
                model.closeLook()
            }
        }
    }

    // MARK: A film's or a picture's own shape

    /// A film or a picture gets its own shape, so there's no band above or below it: as wide as the window is, as tall as
    /// that makes it, with its top where it was unless that would take it off the screen's foot. Anything else keeps the
    /// size it was given. While an edge is being dragged the drag keeps the shape (`windowWillResize`), so the window isn't
    /// moved under the pointer: it's fitted once the drag ends.
    func fit() {
        guard let panel = window, panel.isVisible, !panel.inLiveResize, let target = shaped(width: panel.frame.width, on: panel.screen)
        else { return }
        var frame = panel.frame
        frame.origin.y = frame.maxY - target.height
        frame.size = target
        frame = Self.onScreen(frame, panel.screen)
        let now = panel.frame
        guard abs(frame.minY - now.minY) > 1 || abs(frame.maxY - now.maxY) > 1 || abs(frame.width - now.width) > 1 else { return }
        fits += 1
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.isReduced ? 0 : 0.2
            panel.animator().setFrame(frame, display: true)
        }
    }

    /// Dragging an edge keeps the shape too.
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        shaped(width: frameSize.width, on: sender.screen) ?? frameSize
    }

    /// The drag is over: anything that changed during it, such as the header wrapping onto another line, is fitted now, once.
    func windowDidEndLiveResize(_ notification: Notification) {
        fit()
    }

    /// The window's size for this width, with the card's own parts above and below the picture. Too tall for the screen,
    /// it's narrower instead.
    private func shaped(width: CGFloat, on screen: NSScreen?) -> NSSize? {
        guard let model, let look = model.look, model.lookDetails.node == look.node, let aspect = model.lookDetails.aspect,
            aspect > 0, model.lookChrome > 0
        else { return nil }
        let chrome = model.lookChrome
        var width = max(width, 360)
        var height = chrome + width / aspect
        let room = ((screen ?? NSScreen.main)?.visibleFrame.height ?? 900) - 24
        if height > room {
            height = room
            width = max((height - chrome) * aspect, 360)
        }
        return NSSize(width: width.rounded(), height: height.rounded())
    }
}

/// What the card's window shows: the card for what you're looking at, filling it. While the window fades out, the card
/// it had stays in it.
private struct LookWindow: View {
    let model: AppModel
    @State private var lastShown: Look?

    var body: some View {
        Group {
            if let look = model.look ?? lastShown, let tree = model.tree {
                LookCard(model: model, look: look, isFolder: LookContents.isFolder(look.node, in: tree))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .glassEffect(.regular.tint(.black.opacity(0.42)), in: Rectangle())
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .focusEffectDisabled()
        // The window never takes the keyboard from the main one, so every click on it is a first click: it has to count.
        .allowsWindowActivationEvents(true)
        .onChange(of: model.look, initial: true) { _, look in if let look { lastShown = look } }
    }
}
