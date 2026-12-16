import AppKit
import Foundation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

extension ScriptRunner {
    /// The window itself: its size, its pictures, the pointer over it.
    enum WindowStep: String, CaseIterable {
        case panel, scrolls, panelscroll, voiceover, size, jiggle, collide, timescale, shotwindow, shot, drawn, about, film, ringfilm, mouse, click,
            activate, float, hide, unhide, minimize, restore, lose, redraw, stopwhenhidden, toolbar, windowid, frame, press
    }

    static func runWindowStep(_ command: WindowStep, _ argument: String, _ model: AppModel) async {
        switch command {
        case .panel:
            model.showPanel(argument != "off")
        case .scrolls:
            // Where each list in the window starts and is scrolled to, beside the room kept for the toolbar above it. A list
            // whose top is out of sight under the toolbar shows as scrolled past that room.
            guard let w = mainWindow, let root = w.contentView?.superview else { print("no window"); return }
            func walk(_ view: NSView) {
                if let scroll = view as? NSScrollView, !scroll.isHiddenOrHasHiddenAncestor, scroll.frame.width > 40 {
                    let frame = scroll.convert(scroll.bounds, to: nil)
                    print(
                        String(
                            format: "scroll x %.0f top %.0f, %.0f × %.0f: room %.0f, scrolled to %.0f, content %.0f tall",
                            frame.minX, w.frame.height - frame.maxY, frame.width, frame.height, scroll.contentInsets.top,
                            scroll.contentView.bounds.minY, scroll.documentView?.frame.height ?? 0))
                }
                view.subviews.forEach(walk)
            }
            walk(root)
        case .panelscroll:
            // panelscroll 400: the inspector's list scrolled that far down from its top, as a scroll there would.
            guard let w = mainWindow, let root = w.contentView?.superview, let y = Double(argument) else { return }
            var lists: [NSScrollView] = []
            func find(_ view: NSView) {
                if let scroll = view as? NSScrollView, !scroll.isHiddenOrHasHiddenAncestor, scroll.frame.width > 40 { lists.append(scroll) }
                view.subviews.forEach(find)
            }
            find(root)
            guard let list = lists.max(by: { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }) else {
                print("panelscroll: no list"); return
            }
            let most = max((list.documentView?.frame.height ?? 0) - list.contentView.bounds.height, -list.contentInsets.top)
            list.contentView.scroll(to: NSPoint(x: 0, y: min(y - list.contentInsets.top, most)))
            list.reflectScrolledClipView(list.contentView)
            try? await Task.sleep(for: .milliseconds(200))
            print(String(format: "panelscroll: scrolled to %.0f", list.contentView.bounds.minY))
        case .voiceover:
            guard let view = model.mapView else { return }
            func heard() -> String {
                (view.accessibilityChildren() ?? []).prefix(8).compactMap { $0 as? NSAccessibilityElement }.map {
                    "\($0.accessibilityLabel() ?? "?") (\(($0.accessibilityValue() as? String) ?? "?"))"
                }.joined(separator: ", ")
            }
            print("voiceover \(view.accessibilityLabel() ?? "?"): \(heard())")
            if argument == "press", let first = view.accessibilityChildren()?.first as? NSAccessibilityElement {
                _ = first.accessibilityPerformPress()
                try? await Task.sleep(for: .milliseconds(600))
                print("voiceover after pressing \(first.accessibilityLabel() ?? "?"): \(view.accessibilityLabel() ?? "?"): \(heard())")
            }
        case .size:
            // size w h [x y [fixed]]: with fixed (1) the window can't be resized from then on, so it keeps a size larger than
            // the screen (a recording at a size this screen can't show: macOS fits a resizable window between the menu bar
            // and the Dock, and still draws the part of a window past the screen's edges).
            let numbers = argument.split(separator: " ").compactMap { Double($0) }
            guard [2, 4, 5].contains(numbers.count), numbers.allSatisfy(\.isFinite) else {
                print("size \(argument): needs w h [x y [fixed]]"); return
            }
            guard let w = mainWindow else { print("size \(argument): no window"); return }
            guard let size = windowSize(numbers[0], numbers[1], of: w, for: "size \(argument)") else { return }
            if numbers.count == 5, numbers[4] != 0 { w.styleMask.remove(.resizable) }
            // At once, even in the same instant as the step before's animated change: `Motion.animate` makes that safe.
            var frame = w.frame
            frame.origin.y += frame.height - size.height
            frame.size = size
            if numbers.count >= 4, let screen = w.screen ?? NSScreen.main {
                frame.origin = CGPoint(x: screen.frame.minX + numbers[2], y: screen.frame.maxY - numbers[3] - size.height)
            }
            w.setFrame(frame, display: true)
        case .jiggle:
            // New frames all the time, so that animated changes meet them in the same turn of the run loop.
            guard let w = mainWindow, let seconds = seconds(argument, for: "jiggle") else { return }
            let start = w.frame.size
            let until = Date().addingTimeInterval(seconds)
            var flip = false, frames = 0
            let timer = Timer(timeInterval: 0.008, repeats: true) { timer in
                MainActor.assumeIsolated {
                    guard Date() < until else {
                        timer.invalidate()
                        print(
                            "jiggle: \(frames) new frames, from \(Int(start.width))x\(Int(start.height)) to \(Int(w.frame.width))x\(Int(w.frame.height))"
                        )
                        return
                    }
                    var frame = w.frame
                    frame.size.width += flip ? 3 : -3
                    flip.toggle()
                    w.setFrame(frame, display: true)
                    frames += 1
                }
            }
            RunLoop.main.add(timer, forMode: .common)
        case .collide:
            // collide 860 620 asks for that size; without numbers, a little smaller than now. With `mode` it switches the mode
            // (Free Up, Backup) instead of the view, which also opens the inspector and changes the bottom row. With `hot` it
            // points at a suggestion's box as the ring does, which scrolls the inspector to it a turn later.
            guard let w = mainWindow else { return }
            let words = argument.split(separator: " ")
            let numbers = words.compactMap { Double($0) }
            var frame = w.frame
            let asked =
                numbers.count == 2 ? CGSize(width: numbers[0], height: numbers[1]) : CGSize(width: frame.width - 40, height: frame.height - 30)
            guard let size = windowSize(asked.width, asked.height, of: w, for: "collide \(argument)") else { return }
            if words.contains("hot") {
                // The last box, or the first when it was the last: a scroll with some way to go.
                let boxes = model.boxes.map(\.id)
                model.hotBox = model.hotBox == boxes.last ? boxes.first : boxes.last
            } else {
                Motion.animate(Motion.switching) {
                    if words.contains("mode") {
                        model.setMode(model.mode == .freeUp ? .backup : .freeUp)
                    } else {
                        model.setView(model.view == .map ? .changes : .map)
                    }
                }
            }
            frame.origin.y += frame.height - size.height
            frame.size = size
            w.setFrame(frame, display: true)
            print(String(format: "collide: asked for %.0fx%.0f", frame.width, frame.height))
        case .timescale:
            model.engine.timeScale = Float(argument) ?? 1
        case .shotwindow:
            // A picture of another window, by its title: "shotwindow Update Headroom /path.png".
            guard let cut = argument.range(of: " /") else { print("shotwindow needs a title and a path"); return }
            let title = String(argument[..<cut.lowerBound]), path = String(argument[argument.index(after: cut.lowerBound)...])
            guard let w = NSApp.windows.first(where: { $0.title == title && $0.isVisible }) else { print("no window called \(title)"); return }
            print(await picture(of: w, to: path) ? "shot \(path)" : "no shot at \(path)")
        case .shot:
            guard let w = mainWindow else { print("no window"); return }
            print(await picture(of: w, to: argument) ? "shot \(argument)" : "no shot at \(argument)")
        case .drawn:
            // drawn /path/to/picture.png: the window as the app itself draws it, with no screen needed: for when the screen is
            // locked or asleep, or can't be recorded. The ring is drawn again for it, and everything layered over the ring
            // is there as it is. Glass, blur and other effects the system adds on screen aren't.
            guard let w = mainWindow, let root = w.contentView?.superview, let rootLayer = root.layer, let map = model.mapView,
                let mapLayer = map.layer
            else { print("no window"); return }
            let scale = w.backingScaleFactor
            let width = Int(root.bounds.width * scale), height = Int(root.bounds.height * scale)
            // A window nobody can see draws no frames, so nothing on the ring has moved since it last could be.
            model.engine.settle()
            guard let space = CGColorSpace(name: CGColorSpace.displayP3),
                let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { print("no picture"); return }
            // The ring's own layer is drawn by the GPU, which a layer drawn here knows nothing of. So the ring is drawn into
            // an image, held by a layer inside its own for as long as this takes: never long enough to reach the screen.
            let stand = CALayer()
            stand.frame = mapLayer.bounds
            stand.contents = model.chart.picture(
                width: Int(map.bounds.width * scale), height: Int(map.bounds.height * scale), scale: scale, inPlace: true)
            stand.contentsGravity = .resize
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            mapLayer.addSublayer(stand)
            context.setFillColor(NSColor(Palette.window).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.scaleBy(x: scale, y: scale)
            // What the system draws for glass and blur comes out as flat white or black here, over what's behind it. Those
            // layers are left out, and put back before anything reaches the screen.
            var left: [CALayer] = []
            func leaveOutEffects(_ layer: CALayer) {
                let kind = String(describing: type(of: layer))
                if !layer.isHidden, ["Backdrop", "Chameleon", "Portal", "SDF"].contains(where: kind.contains) {
                    layer.isHidden = true
                    left.append(layer)
                    return
                }
                for sub in layer.sublayers ?? [] { leaveOutEffects(sub) }
            }
            leaveOutEffects(rootLayer)
            rootLayer.render(in: context)
            for layer in left { layer.isHidden = false }
            stand.removeFromSuperlayer()
            CATransaction.commit()
            guard let image = context.makeImage(),
                let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: argument) as CFURL, "public.png" as CFString, 1, nil)
            else {
                print("no picture"); return
            }
            CGImageDestinationAddImage(out, image, nil)
            print(CGImageDestinationFinalize(out) ? "drawn \(argument)" : "couldn't write \(argument)")
        case .about:
            // about /path/to/picture.png: About Headroom from the app menu, as a click on it would open it.
            let titles = { NSApp.windows.filter(\.isVisible).map(\.title) }
            print("open before: \(titles())")
            guard chooseFromAppMenu("About Headroom") else { print("no About item"); return }
            try? await Task.sleep(for: .milliseconds(600))
            print("open after: \(titles())")
            guard let w = NSApp.windows.first(where: { $0.isVisible && $0.title == "About Headroom" }) else {
                print("no About window")
                return
            }
            print(
                "about: \(w.frame.size), resizable \(w.styleMask.contains(.resizable)), minimize \(w.standardWindowButton(.miniaturizeButton)?.isEnabled == true), zoom \(w.standardWindowButton(.zoomButton)?.isEnabled == true)"
            )
            print(await picture(of: w, to: argument) ? "shot \(argument)" : "no shot at \(argument)")
        case .film:
            let parts = argument.split(separator: " ").map(String.init)
            guard parts.count == 3, let length = seconds(parts[0], for: "film"), let step = seconds(parts[1], for: "film") else { return }
            // A count of frames that can be made: a step of zero, or below it, would make it infinite or a trap.
            guard step >= 0.01, (0...360_000).contains(length / step) else {
                print("film \(argument): needs a step of 0.01 s or more, for at most 360,000 frames"); return
            }
            guard let window = mainWindow, mayTakePictures else { return }
            let number = window.windowNumber, name = parts[2], frames = Int(length / step)
            Task.detached {
                for frame in 0..<frames {
                    _ = photograph(window: number, to: name + String(format: "-%03d.png", frame))
                    try? await Task.sleep(for: .seconds(step))
                }
            }
        case .ringfilm:
            // ringfilm 45 60 /path/name: the ring's next 45 frames at 60 a second, drawn off screen as name-000.png and on, so a
            // transition can be watched with no screen. Freeze the ring first (timescale 0), so the window doesn't move it on too.
            let parts = argument.split(separator: " ").map(String.init)
            guard parts.count == 3, let count = Int(parts[0]), let rate = Double(parts[1]), (1...600).contains(count), rate >= 1 else {
                print("ringfilm \(argument): needs a number of frames up to 600, frames a second, and a path"); return
            }
            for frame in 0..<count {
                guard let image = model.engine.picture(width: 800, height: 800, scale: 2, dithered: false, settled: false),
                    let out = CGImageDestinationCreateWithURL(
                        URL(fileURLWithPath: parts[2] + String(format: "-%03d.png", frame)) as CFURL, "public.png" as CFString, 1, nil)
                else { print("ringfilm: no picture"); return }
                CGImageDestinationAddImage(out, image, nil)
                CGImageDestinationFinalize(out)
                model.engine.step(Float(1 / rate))
            }
            print("ringfilm: \(count) frames at \(parts[2])")
        case .mouse, .click:
            guard let p = point(in: argument), let view = model.mapView, let w = mainWindow else { return }
            let at = flipped(p.x, p.y, in: w)
            func event(_ type: NSEvent.EventType) -> NSEvent? { mouseEvent(type, at: at, in: w, clicks: 1, pressure: 1) }
            if command == .mouse {
                if let e = event(.mouseMoved) { view.mouseMoved(with: e) }
                print("mouse \(argument) hover: \(model.hover?.title ?? "nothing"), the middle says: \(model.hoverShown?.title ?? "nothing")")
            } else if let down = event(.leftMouseDown), let up = event(.leftMouseUp) {
                view.mouseDown(with: down)
                view.mouseUp(with: up)
            }
        case .activate:
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            mainWindow?.makeKeyAndOrderFront(nil)
        case .float:
            // Stage Manager shrinks a window it can't bring forward, as on a locked screen. It leaves floating ones alone.
            mainWindow?.level = .floating
            mainWindow?.orderFrontRegardless()
        case .hide:
            NSApp.hide(nil)
        case .unhide:
            NSApp.unhide(nil)
        case .minimize:
            mainWindow?.miniaturize(nil)
        case .restore:
            mainWindow?.deminiaturize(nil)
        case .lose:
            model.mapView?.loseWhatItMayLose()
        case .redraw:
            model.mapView?.startAnimating()
        case .stopwhenhidden:
            // As in real use, where nothing is drawn while the window can't be seen.
            MapHostView.drawsWhenHidden = false
        case .toolbar:
            toolbarReport(argument, model)
        case .windowid:
            // The window's number and frame, for a recorder outside the app.
            if let w = mainWindow {
                print(
                    "window \(w.windowNumber) at \(Int(w.frame.minX)),\(Int(w.frame.minY)) \(Int(w.frame.width))x\(Int(w.frame.height)), backing \(w.backingScaleFactor)"
                )
            }
        case .frame:
            // Where the window is, whether it fills the screen, and whether it has been told to move.
            if let w = mainWindow {
                print(
                    "frame \(argument): \(Int(w.frame.minX)),\(Int(w.frame.minY)) \(Int(w.frame.width))x\(Int(w.frame.height)) zoomed \(w.isZoomed); moves started \(model.mapView?.windowMovesStarted ?? -1); selected \(model.selected.map { model.displayName($0) } ?? "nothing")"
                )
            }
        case .press:
            // press x y clicks [dx dy]: a click, double-click or drag at points from the window's top left, given straight to
            // the app. Your real pointer doesn't move. `press piece` picks the middle of the biggest piece on the ring.
            guard let w = mainWindow else { return }
            var parts = argument.split(separator: " ").map(String.init)
            var x = 0.0, y = 0.0
            var flags: NSEvent.ModifierFlags = []
            if parts.first == "cmd" {
                parts.removeFirst()
                flags = .command
            }
            if parts.first == "piece" {
                parts.removeFirst()
                guard let piece = biggestPiece(model) else { print("press: no piece among \(model.engine.layout.pieces.count)"); return }
                let spot = middle(of: piece, model)
                x = spot.x
                y = spot.y
            } else {
                guard parts.count >= 3, let px = Double(parts[0]), let py = Double(parts[1]) else { return }
                x = px
                y = py
                parts.removeFirst(2)
            }
            let clicks = clickCount(Int(parts.first ?? "1") ?? 1, for: "press")
            let dx = parts.count > 2 ? Double(parts[1]) ?? 0 : 0, dy = parts.count > 2 ? Double(parts[2]) ?? 0 : 0
            guard [x, y, dx, dy].allSatisfy({ $0.isFinite && abs($0) < 1e6 }) else { print("press \(argument): not a place in the window"); return }
            func send(_ type: NSEvent.EventType, _ px: Double, _ py: Double, count: Int) {
                if let event = mouseEvent(type, at: flipped(px, py, in: w), in: w, clicks: count, pressure: 1, flags: flags) {
                    NSApp.sendEvent(event)
                }
            }
            print("press at \(Int(x)),\(Int(y)) lands on \(viewKind(at: flipped(x, y, in: w), in: w))")
            for click in 1...clicks {
                send(.leftMouseDown, x, y, count: click)
                if dx != 0 || dy != 0 {
                    for step in 1...6 { send(.leftMouseDragged, x + dx * Double(step) / 6, y + dy * Double(step) / 6, count: click) }
                }
                send(.leftMouseUp, x + dx, y + dy, count: click)
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    /// `toolbar [label]`: the toolbar as the window lays it out, in points from the window's left. Each item, and whether
    /// it's in the overflow menu; the two switches with their segments, the room between them and how far the pair sits off
    /// the map's middle; the search field; and the ring under the toolbar. `toolbar tree` also prints the views each
    /// switch sits in.
    private static func toolbarReport(_ argument: String, _ model: AppModel) {
        guard let w = mainWindow, let frameView = w.contentView?.superview else { print("toolbar \(argument): no window"); return }
        // `toolbar hide` and `toolbar show`, as View › Hide Toolbar would, where the menu offers it.
        if argument == "hide" || argument == "show" { w.toolbar?.isVisible = argument == "show" }
        // `toolbar pick Changes`: that segment of a switch chosen as a click chooses it, and the switch told so.
        if argument.hasPrefix("pick ") {
            let name = String(argument.dropFirst(5))
            var done = false
            func pick(_ view: NSView) {
                if !done, let control = view as? NSSegmentedControl, !control.isHiddenOrHasHiddenAncestor,
                    let index = (0..<control.segmentCount).first(where: { control.label(forSegment: $0) == name })
                {
                    control.selectedSegment = index
                    done = control.sendAction(control.action, to: control.target)
                }
                view.subviews.forEach(pick)
            }
            pick(frameView)
            print("toolbar \(argument): \(done ? "picked" : "no segment called \(name)")")
            return
        }
        let items = w.toolbar?.items ?? []
        let shown = Set((w.toolbar?.visibleItems ?? []).map(\.itemIdentifier))
        let least = w.frameRect(forContentRect: NSRect(origin: .zero, size: w.contentMinSize)).size
        print(
            String(
                format: "toolbar %@: window %.0f × %.0f, narrowest %.0f × %.0f; toolbar %@, %d items, %d in the overflow menu",
                argument as NSString, w.frame.width, w.frame.height, max(least.width, w.minSize.width), max(least.height, w.minSize.height),
                w.toolbar?.isVisible == true ? "shown" : "hidden", items.count, items.filter { !shown.contains($0.itemIdentifier) }.count))
        func span(_ r: NSRect) -> String { String(format: "%.0f to %.0f", r.minX, r.maxX) }
        for item in items {
            let name = item.label.isEmpty ? item.itemIdentifier.rawValue : item.label
            let place = item.view.map { span($0.convert($0.bounds, to: nil)) } ?? ""
            print("  item \(name.suffix(48)) \(shown.contains(item.itemIdentifier) ? place : "in the overflow menu")")
        }
        // What's in the title bar: above the window's content area. A control SwiftUI keeps out of sight is left out.
        let titleBarFloor = w.contentLayoutRect.maxY - 1
        var switches: [(control: NSSegmentedControl, frame: NSRect)] = []
        var searchFields: [NSRect] = []
        func walk(_ view: NSView) {
            guard !view.isHiddenOrHasHiddenAncestor, view.alphaValue > 0.01 else { return }
            let frame = view.convert(view.bounds, to: nil)
            if frame.minY >= titleBarFloor, frame.width > 0 {
                if let control = view as? NSSegmentedControl { switches.append((control, frame)) }
                if view is NSSearchField { searchFields.append(frame) }
            }
            view.subviews.forEach(walk)
        }
        walk(frameView)
        switches.sort { $0.frame.minX < $1.frame.minX }
        for (control, frame) in switches {
            let segments = (0..<control.segmentCount).map {
                String(format: "%@ %.0f", (control.label(forSegment: $0) ?? "?") as NSString, control.width(forSegment: $0))
            }
            print(
                String(
                    format: "  switch %@, %.0f × %.0f, size %d, style %d, font %.1f, selected %d: %@", span(frame) as NSString, frame.width,
                    frame.height, Int(control.controlSize.rawValue), control.segmentStyle.rawValue, control.font?.pointSize ?? 0,
                    control.selectedSegment, segments.joined(separator: " | ") as NSString))
            if argument.contains("tree") {
                var view: NSView? = control.superview
                while let at = view, at !== frameView {
                    print("    in \(type(of: at)) \(span(at.convert(at.bounds, to: nil)))")
                    view = at.superview
                }
            }
        }
        for (a, b) in zip(switches, switches.dropFirst()) {
            print(String(format: "  room between switches %.0f", b.frame.minX - a.frame.maxX))
        }
        if let first = switches.first, let last = switches.last {
            print(String(format: "  switches' middle %.0f off the map's", (first.frame.minX + last.frame.maxX) / 2 - model.ring.center.x))
        }
        // The search field hangs off an empty view of its own (`SearchField` in RootView): this says it's still there. In a
        // narrow window macOS folds it into a button until it's clicked.
        let search = items.first { $0 is NSSearchToolbarItem }
        print(
            search == nil
                ? "  no search item"
                : searchFields.isEmpty ? "  search: folded into a button" : "  search field " + searchFields.map(span).joined(separator: ", "))
        let ring = model.ring
        print(
            String(
                format: "  ring: middle %.0f, %.0f, radius %.0f, map %.0f wide, room from %.0f down; inspector %@", ring.center.x, ring.center.y,
                ring.radius, ring.mapWidth, ring.top,
                model.panelOpen ? String(format: "%.0f wide", (w.contentView?.bounds.width ?? 0) - ring.mapWidth) : "closed"))
    }
}
