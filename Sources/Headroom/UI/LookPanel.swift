import AppKit
import SwiftUI

/// The card Shift-Space opens, as a window of its own. It floats over the map, moves wherever it's dragged, takes the size it's
/// given and opens there again next time. Showing a row of a search's list, it sits beside that row instead (`follow`).
/// It never takes the keyboard from the main window, so Space, Esc and the arrows work as before, and it's out of sight
/// while you're in another app.
@MainActor
final class LookPanel: NSObject, NSWindowDelegate {
    static let shared = LookPanel()

    private(set) var window: NSPanel?
    /// How many times it has changed the window's shape, for a scripted check.
    private(set) var fits = 0
    private weak var model: AppModel?
    private var miniaturizing: Any?
    private static let autosaveName = "Look"
    /// It sits beside the lit row of a search's list, so where it is now isn't where you left it, and isn't kept.
    private(set) var besideFind = false
    /// It was dragged since it opened: it stays where it was put until it closes.
    private var movedByHand = false
    /// Opened on a row the list hasn't laid out yet: it shows once the row has a place, never first somewhere else.
    private var waitingFor: SearchRow?

    func show(for model: AppModel) {
        self.model = model
        let panel = window ?? make(for: model)
        if window == nil {
            window = panel
            placeWhereLeft(panel, for: model)
            watchMainWindow()
        } else if besideFind, !panel.isVisible, model.findBesideLook() == nil {
            // Opened from the ring after it last sat beside the list: back where you left it.
            besideFind = false
            placeWhereLeft(panel, for: model)
        }
        if let row = model.findBesideLook(), !(panel.isVisible && movedByHand) {
            besideFind = true
            guard let place = model.screenPlace(of: row) else {
                wait(for: row)
                return
            }
            move(panel, to: frame(of: panel, beside: place.row, list: place.list, staying: panel.isVisible), animated: panel.isVisible)
        }
        if !panel.isVisible { panel.orderFront(nil) }
        fit()
    }

    func hide() {
        waitingFor = nil
        movedByHand = false
        goingTo = nil
        window?.orderOut(nil)
    }

    /// Where you left it last time, or beside the piece the first time. A scripted check always starts beside it.
    private func placeWhereLeft(_ panel: NSPanel, for model: AppModel) {
        let restored = AppModel.remembersWindow && panel.setFrameUsingName(Self.autosaveName) && isOnAScreen(panel.frame)
        // A frame saved before the card was kept on the screen may reach below it.
        panel.setFrame(restored ? Self.onScreen(panel.frame, panel.screen) : firstFrame(for: model), display: false)
    }

    /// Where you leave it is kept as you move it, unless it's beside the list, where the list put it.
    private func keepFrame() {
        guard AppModel.remembersWindow, !besideFind, let window, window.isVisible else { return }
        window.saveFrame(usingName: Self.autosaveName)
    }

    func windowWillMove(_ notification: Notification) {
        // Only a drag sends this: where you put it now is yours, kept, and it stops following the list until it closes.
        guard window?.isVisible == true else { return }
        movedByHand = true
        besideFind = false
    }

    func windowDidMove(_ notification: Notification) { keepFrame() }

    func windowDidResize(_ notification: Notification) { keepFrame() }

    // MARK: Beside the search's list

    /// The lit row it shows was laid out somewhere new: it lit, or the list scrolled. The card opened on it shows now;
    /// one already open follows it.
    func follow(_ model: AppModel) {
        guard let panel = window, let row = model.findBesideLook(), let place = model.screenPlace(of: row) else { return }
        if waitingFor != nil {
            guard waitingFor == row else { return }
            waitingFor = nil
            move(panel, to: frame(of: panel, beside: place.row, list: place.list, staying: false), animated: false)
            panel.orderFront(nil)
            fit()
            return
        }
        guard panel.isVisible, !movedByHand else { return }
        besideFind = true
        move(panel, to: frame(of: panel, beside: place.row, list: place.list, staying: true), animated: true)
    }

    /// A row the list never lays out, as one far below what's in sight, mustn't keep the card from showing.
    private func wait(for row: SearchRow) {
        waitingFor = row
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self, self.waitingFor == row, let panel = self.window else { return }
            self.waitingFor = nil
            panel.orderFront(nil)
            self.fit()
        }
    }

    /// How far the card's name is under its top edge, past how far a row's name is under the row's: the card's top is
    /// that far above the row's, so the two names are level (`LookCard`'s header, `ListRow`).
    private static let nameDrop = Kit.Space.section - Kit.Space.medium

    /// Beside a row of the list, on the map's side of it, or on the other side when the map has no room for it. Its name is
    /// level with the row's. While it's `staying`, it stays put as long as the row is beside it, and moves only as far as
    /// the row has gone past its top or its foot.
    private func frame(of panel: NSPanel, beside row: NSRect, list: NSRect, staying: Bool) -> NSRect {
        let screen = model?.mapView?.window?.screen ?? panel.screen
        let room = (screen ?? NSScreen.main)?.visibleFrame ?? list
        var frame = heading(panel)
        var x = list.minX - Kit.Space.large - frame.width
        if x < room.minX, list.maxX + Kit.Space.large + frame.width <= room.maxX { x = list.maxX + Kit.Space.large }
        x = max(x, room.minX)
        let alongside = staying && abs(frame.minX - x) < 1
        if !alongside || row.maxY > frame.maxY {
            frame.origin.y = row.maxY + Self.nameDrop - frame.height
        } else if row.minY < frame.minY {
            frame.origin.y = row.minY - Self.nameDrop
        }
        frame.origin.x = x
        return Self.onScreen(frame, screen)
    }

    private func move(_ panel: NSPanel, to frame: NSRect, animated: Bool) {
        let now = heading(panel)
        guard abs(frame.minX - now.minX) > 1 || abs(frame.minY - now.minY) > 1 else { return }
        animate(panel, to: frame, for: animated ? 0.15 : 0)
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
        guard let panel = window, panel.isVisible, !panel.inLiveResize else { return }
        let now = heading(panel)
        guard let target = shaped(width: now.width, on: panel.screen) else { return }
        var frame = now
        frame.origin.y = frame.maxY - target.height
        frame.size = target
        frame = Self.onScreen(frame, panel.screen)
        guard abs(frame.minY - now.minY) > 1 || abs(frame.maxY - now.maxY) > 1 || abs(frame.width - now.width) > 1 else { return }
        fits += 1
        animate(panel, to: frame, for: 0.2)
    }

    /// Where the window is going: the frame the last move asked for while it's still on its way, else where it is. Taking
    /// the shape and following the list both start from it, so neither stops the other halfway.
    private var goingTo: NSRect?

    private func heading(_ panel: NSPanel) -> NSRect { goingTo ?? panel.frame }

    private func animate(_ panel: NSPanel, to frame: NSRect, for duration: TimeInterval) {
        let duration = Motion.isReduced ? 0 : duration
        goingTo = duration > 0 ? frame : nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            panel.animator().setFrame(frame, display: true)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                if self?.goingTo == frame { self?.goingTo = nil }
            }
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
