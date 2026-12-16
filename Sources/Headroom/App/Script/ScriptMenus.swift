import AppKit
import Foundation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

extension ScriptRunner {
    /// Menus, shortcuts and the clipboard.
    enum MenusStep: String, CaseIterable {
        case titlemenu, menu, action, clipboard, menubar, key, menuitem, copyroute, keys, type, keydown
    }

    static func runMenusStep(_ command: MenusStep, _ argument: String, _ model: AppModel) async {
        switch command {
        case .titlemenu:
            // titlemenu Travel SSD: the window title's menu, opened as a click on the title opens it; after a moment the item
            // with that name is chosen from inside it while it's open, and it closes. Nothing touches your real pointer.
            guard let w = mainWindow else { return }
            let wanted = argument, title = flipped(226, 19, in: w)
            _ = firstMenu(
                openedBy: {
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        if let event = mouseEvent(type, at: title, in: w, clicks: 1, pressure: 1) { NSApp.sendEvent(event) }
                    }
                },
                then: { menu in
                    print("titlemenu: \(menu.items.map { $0.isSeparatorItem ? "—" : $0.title })")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        let index = menu.items.firstIndex { $0.title.contains(wanted) }
                        print("titlemenu: choosing \(index.map { menu.items[$0].title } ?? "nothing")")
                        if let index { menu.performActionForItem(at: index) }
                        menu.cancelTracking()
                    }
                })
        case .menu:
            let thing = resolve(argument, model).map { NamedThing($0) } ?? model.actionTarget
            let titles = model.actions(for: thing).map { action in
                (action.startsGroup ? "| " : "") + action.title
                    + (action.submenu.isEmpty
                        ? ""
                        : " > ["
                            + action.submenu.map { ($0.startsGroup ? "| " : "") + ($0.isNote ? "(\($0.title))" : $0.title) }.joined(separator: ", ")
                            + "]")
            }
            print("menu \(argument): \(titles.joined(separator: ", "))")
        case .action:
            let actions = model.actions(for: model.actionTarget)
            if let action = (actions + actions.flatMap(\.submenu)).first(where: { $0.title == argument }) {
                action.run()
            } else {
                print("no such action: \(argument)")
            }
            try? await Task.sleep(for: .milliseconds(60))
        case .clipboard:
            print("clipboard \(argument): \(AppModel.clipboard.string(forType: .string) ?? "nothing") | pill: \(model.tip ?? "none")")
        case .menubar:
            func refresh(_ menu: NSMenu) {
                menu.delegate?.menuNeedsUpdate?(menu)
                menu.update()
                menu.items.compactMap(\.submenu).forEach(refresh)
            }
            func words(_ items: [NSMenuItem]) -> String {
                // Hidden items are only there for their keys, such as the Globe key's, and nobody sees them.
                items.filter { !$0.isSeparatorItem && !$0.isHidden }.map { item in
                    let mask = item.keyEquivalentModifierMask
                    let keys = [(NSEvent.ModifierFlags.control, "⌃"), (.shift, "⇧"), (.option, "⌥"), (.command, "⌘")]
                        .filter { mask.contains($0.0) }.map(\.1).joined()
                    let key =
                        item.keyEquivalent.isEmpty
                        ? "" : " [\(keys)\(item.keyEquivalent == "\u{7F}" || item.keyEquivalent == "\u{8}" ? "⌫" : item.keyEquivalent)]"
                    return (item.state == .on ? "✓" : "") + item.title + (item.isEnabled ? "" : " (off)") + key
                        + (item.submenu.map { " > (" + words($0.items) + ")" } ?? "")
                }.joined(separator: ", ")
            }
            for top in NSApp.mainMenu?.items ?? [] {
                let items = top.submenu?.items ?? []
                top.submenu.map(refresh)
                print("\(top.title): " + words(items))
            }
        case .key:
            guard let w = mainWindow else { return }
            let parts = argument.split(separator: " ").map(String.init)
            guard let key = parts.first else { return }
            var flags: NSEvent.ModifierFlags = []
            if parts.contains("cmd") { flags.insert(.command) }
            if parts.contains("opt") { flags.insert(.option) }
            if parts.contains("shift") { flags.insert(.shift) }
            let characters = key == "delete" ? String(KeyEquivalent.delete.character) : (parts.contains("shift") ? key.uppercased() : key)
            let codes: [String: UInt16] = ["c": 8, "o": 31, "r": 15, "y": 16, "z": 6, "[": 33, "]": 30, "delete": 51]
            guard let event = keyDown(codes[key] ?? 0, typing: characters, flags: flags, in: w) else { return }
            print("key \(argument): \(NSApp.mainMenu?.performKeyEquivalent(with: event) == true ? "handled" : "not handled")")
            try? await Task.sleep(for: .milliseconds(60))
        case .menuitem:
            let parts = argument.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, var menu = NSApp.mainMenu?.items.first(where: { $0.title == parts[0] })?.submenu else {
                print("no such menu item: \(argument)")
                return
            }
            let path = parts[1].components(separatedBy: " > ")
            for (step, title) in path.enumerated() {
                menu.delegate?.menuNeedsUpdate?(menu)
                menu.update()
                guard let at = menu.items.firstIndex(where: { $0.title == title }) else {
                    print("no such menu item: \(argument)")
                    return
                }
                if step == path.count - 1 {
                    menu.performActionForItem(at: at)
                } else if let submenu = menu.items[at].submenu {
                    menu = submenu
                } else {
                    print("no submenu at \(title)")
                    return
                }
            }
            try? await Task.sleep(for: .milliseconds(60))
        case .copyroute:
            print(
                "⌘C \(argument): \(model.wouldCopySelectedText ? "selected text" : "the name of \(model.actionTarget.nodes.map { model.realName(of: $0) })"), first responder \(mainWindow?.firstResponder.map { String(describing: type(of: $0)) } ?? "none")"
            )
        case .keys:
            for character in argument { model.handleScriptKey(character) }
        case .type:
            // Text typed into whatever has the keyboard in the window, a key at a time, given to the window alone.
            guard let w = mainWindow else { return }
            if argument.isEmpty {
                print("type: the keyboard is with \(w.firstResponder.map { String(describing: type(of: $0)) } ?? "nothing")")
                return
            }
            for character in argument {
                if let event = keyDown(0, typing: String(character), flags: [], in: w) { w.sendEvent(event) }
            }
        case .keydown:
            // A key as the app gets it, not the menu bar: keydown 49 is space, keydown 123 cmd is ⌘←.
            let words = argument.split(separator: " ")
            guard let w = mainWindow, let first = words.first, let code = UInt16(first) else { return }
            var flags: NSEvent.ModifierFlags = []
            for word in words.dropFirst() {
                switch word {
                case "cmd": flags.insert(.command)
                case "opt": flags.insert(.option)
                case "shift": flags.insert(.shift)
                case "ctrl": flags.insert(.control)
                default: break
                }
            }
            if let event = keyDown(code, typing: " ", flags: flags, in: w) { NSApp.sendEvent(event) }
            try? await Task.sleep(for: .milliseconds(120))
        }
    }

    /// The card that Shift-Space opens.
    enum CardStep: String, CaseIterable {
        case look, cardpress, carddrag, cardframe, card, carddrawn, cardhit, closemain, reopenmain
    }

    static func runCardStep(_ command: CardStep, _ argument: String, _ model: AppModel) async {
        switch command {
        case .look:
            if let node = resolve(argument, model) { model.openLook(node) } else { model.toggleLook() }
            try? await Task.sleep(for: .milliseconds(400))
        case .cardpress:
            // cardpress x y [clicks]: a click on the card's window, at points from its top left, given to the app alone.
            guard let w = LookPanel.shared.window, w.isVisible else { print("cardpress: no card"); return }
            let numbers = argument.split(separator: " ").compactMap { Double($0) }
            guard numbers.count >= 2, numbers.allSatisfy({ $0.isFinite && abs($0) < 1e6 }) else {
                print("cardpress \(argument): needs x y [clicks]"); return
            }
            let at = flipped(numbers[0], numbers[1], in: w)
            let target = w.contentView?.hitTest(at)
            print("cardpress at \(Int(numbers[0])),\(Int(numbers[1])) lands on \(target.map { String(describing: type(of: $0)) } ?? "nothing")")
            for click in 1...clickCount(numbers.count > 2 ? Int(numbers[2]) : 1, for: "cardpress") {
                for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
                    if let event = mouseEvent(type, at: at, in: w, clicks: click, pressure: 1) { NSApp.sendEvent(event) }
                }
            }
            try? await Task.sleep(for: .milliseconds(400))
        case .carddrag:
            // carddrag x y dx dy: a press on the card's window that moves the pointer this far before letting go.
            guard let w = LookPanel.shared.window, w.isVisible else { print("carddrag: no card"); return }
            let numbers = argument.split(separator: " ").compactMap { Double($0) }
            guard numbers.count == 4, numbers.allSatisfy({ $0.isFinite && abs($0) < 1e6 }) else {
                print("carddrag \(argument): needs x y dx dy"); return
            }
            let before = w.frame.origin
            func event(_ type: NSEvent.EventType, _ dx: Double, _ dy: Double) -> NSEvent? {
                mouseEvent(type, at: flipped(numbers[0] + dx, numbers[1] + dy, in: w), in: w, clicks: 1, pressure: 1)
            }
            // What follows the press is waiting before it, as when a hand drags.
            for step in 1...8 {
                if let e = event(.leftMouseDragged, numbers[2] * Double(step) / 8, numbers[3] * Double(step) / 8) {
                    NSApp.postEvent(e, atStart: false)
                }
            }
            if let up = event(.leftMouseUp, numbers[2], numbers[3]) { NSApp.postEvent(up, atStart: false) }
            if let down = event(.leftMouseDown, 0, 0) { NSApp.sendEvent(down) }
            try? await Task.sleep(for: .milliseconds(300))
            print("carddrag: moved from \(Int(before.x)),\(Int(before.y)) to \(Int(w.frame.minX)),\(Int(w.frame.minY))")
        case .cardframe:
            // cardframe x y w h: as if the card's window had been dragged and sized there, its top left from the screen's.
            guard let w = LookPanel.shared.window, let screen = w.screen ?? NSScreen.main else { print("cardframe: no card"); return }
            let numbers = argument.split(separator: " ").compactMap { Double($0) }
            guard numbers.count == 4, numbers.allSatisfy({ $0.isFinite && abs($0) < 1e6 }), numbers[2] > 0, numbers[3] > 0 else {
                print("cardframe \(argument): needs x y w h"); return
            }
            w.setFrame(
                NSRect(x: screen.frame.minX + numbers[0], y: screen.frame.maxY - numbers[1] - numbers[3], width: numbers[2], height: numbers[3]),
                display: true)
        case .card:
            // What the card is showing, and what its first button would do.
            if let look = model.look, let tree = model.tree {
                print(
                    "card \(argument): \(model.realName(of: look.node)) on the \(look.onLeft ? "left" : "right"), \(model.lookRows(of: look.node, in: tree).count) rows, \(look.back.count) back, cursor \(model.lookCursor.map(String.init) ?? "none"), facts: \(model.facts(of: look.node) ?? "none"), lit: \(model.hover?.title ?? "nothing")"
                )
                let place =
                    LookPanel.shared.window.map { w in
                        "window \(Int(w.frame.width))x\(Int(w.frame.height)) at \(Int(w.frame.minX)),\(Int(w.frame.minY))\(w.isVisible ? "" : ", hidden"), key \(w.isKeyWindow), main window at \(Int(model.mapView?.window?.frame.minX ?? -1)),\(Int(model.mapView?.window?.frame.minY ?? -1))"
                    } ?? "no window"
                let details = model.lookDetails
                print(
                    "  \(place); media \(details.media ?? "none"), aspect \(details.aspect.map { String(format: "%.3f", $0) } ?? "none"), use \(details.lastUse ?? "none"), frees \(details.frees.map(formatBytes) ?? "?"); selected \(model.selected.map { model.realName(of: $0) } ?? "nothing"), planned \(model.isPlanned(look.node)), playing \(model.lookIsPlaying), main window key \(model.mapView?.window?.isKeyWindow == true)"
                )
                // How often its window has changed shape, where the screen's room is, and how the room is shared out.
                if let w = LookPanel.shared.window, let screen = w.screen ?? NSScreen.main {
                    let room = screen.visibleFrame, content = model.lookContentFrame
                    let map = model.mapView?.window
                    print(
                        "  the map's window \(map.map { "\($0.windowNumber)\($0.isMiniaturized ? ", minimized" : "")" } ?? "none"), the main window \(mainWindow.map { String($0.windowNumber) } ?? "none")"
                    )
                    print(
                        "  fits \(LookPanel.shared.fits); screen's room \(Int(room.minY)) to \(Int(room.maxY)), window \(Int(w.frame.minY)) to \(Int(w.frame.maxY))\(w.frame.minY < room.minY ? " BELOW THE SCREEN'S ROOM" : ""); card's own parts \(Int(model.lookChrome)), the rest \(Int(content.width))x\(Int(content.height))"
                    )
                }
            } else {
                print("card \(argument): closed")
            }
        case .carddrawn:
            // carddrawn /path/to/picture.png: the card's window as the app itself draws it, as `drawn` draws the main one: no
            // screen needed, and glass comes out flat. A film's picture is drawn by the GPU, so it isn't there.
            guard let w = LookPanel.shared.window, w.isVisible else { print("carddrawn: no card"); return }
            print(drawLayers(of: w, to: argument) ? "carddrawn \(argument)" : "couldn't draw \(argument)")
        case .cardhit:
            // cardhit x y: what a click at points from the card's top left would land on. Only on a film's picture is it then
            // clicked, there and nowhere else, so this can't press anything else on the card; it says whether the film plays.
            guard let w = LookPanel.shared.window, w.isVisible else { print("cardhit: no card"); return }
            let numbers = argument.split(separator: " ").compactMap { Double($0) }
            guard numbers.count == 2, numbers.allSatisfy({ $0.isFinite && abs($0) < 1e6 }) else { print("cardhit \(argument): needs x y"); return }
            let at = flipped(numbers[0], numbers[1], in: w)
            let target = w.contentView?.hitTest(at)
            let kind = target.map { String(describing: type(of: $0)) } ?? "nothing"
            print("cardhit at \(Int(numbers[0])),\(Int(numbers[1])) lands on \(kind)")
            guard kind.contains("FilmClick") else { return }
            let before = model.lookIsPlaying
            let events = [NSEvent.EventType.leftMouseDown, .leftMouseUp].compactMap { mouseEvent($0, at: at, in: w, clicks: 1, pressure: 1) }
            for event in events { w.sendEvent(event) }
            try? await Task.sleep(for: .milliseconds(700))
            print("cardhit: playing \(before) before the click given to the window, \(model.lookIsPlaying) after")
            // A copy behind other windows may not get a made-up click through its window: given to the view it lands on.
            if model.lookIsPlaying == before, let target, events.count == 2 {
                target.mouseDown(with: events[0])
                target.mouseUp(with: events[1])
                try? await Task.sleep(for: .milliseconds(700))
                print("cardhit: playing \(before) before the click given to \(kind), \(model.lookIsPlaying) after")
            }
        case .closemain:
            // Closes the main window, as its close button does, for a check that opens it again (`menuitem Window Headroom`)
            // and watches the card follow the new one. Another window has to be open, or closing the last one quits.
            guard let w = mainWindow else { print("closemain: no main window"); return }
            let others = NSApp.windows.filter { $0 !== w && $0.isVisible && !($0 is NSPanel) }.map(\.title)
            guard !others.isEmpty else { print("closemain: no other window is open, so closing it would quit"); return }
            w.close()
            try? await Task.sleep(for: .milliseconds(400))
            print("closemain: closed; open now \(NSApp.windows.filter(\.isVisible).map(\.title))")
        case .reopenmain:
            // As a click on the Dock icon does: the app gets the reopen Apple event, here from itself. If that brings no main
            // window back, as with another window open, it's asked for a new one as AppKit asks after a reopen with none.
            let event = NSAppleEventDescriptor(
                eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEReopenApplication),
                targetDescriptor: NSAppleEventDescriptor(processIdentifier: ProcessInfo.processInfo.processIdentifier),
                returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            do { _ = try event.sendEvent(options: [.noReply], timeout: 2) } catch { print("reopenmain: the reopen event failed: \(error)") }
            try? await Task.sleep(for: .milliseconds(1500))
            var how = "the reopen event"
            if mainWindow == nil {
                how = "a new window"
                _ = NSApp.delegate?.applicationOpenUntitledFile?(NSApp)
                try? await Task.sleep(for: .milliseconds(1500))
            }
            print(
                "reopenmain: \(mainWindow == nil ? "no main window" : "a main window by \(how)"); open now \(NSApp.windows.filter(\.isVisible).map(\.title))"
            )
        }
    }

    /// Chooses an item from the app menu, as a click on it does. False when there's no such item.
    static func chooseFromAppMenu(_ title: String) -> Bool {
        guard let menu = NSApp.mainMenu?.items.first?.submenu, let at = menu.items.firstIndex(where: { $0.title == title }) else { return false }
        menu.performActionForItem(at: at)
        return true
    }

    /// Runs `send`, and hands `opened` the first menu that opens while it does. False when none did.
    static func firstMenu(openedBy send: () -> Void, then opened: @escaping (NSMenu) -> Void) -> Bool {
        var found = false
        let watch = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            guard let menu = note.object as? NSMenu, !found else { return }
            found = true
            opened(menu)
        }
        send()
        NotificationCenter.default.removeObserver(watch)
        return found
    }
}
