import AppKit
import Foundation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

extension ScriptRunner {
    /// Whether the app has been told something is reading its views, for `axlist` and `axpress`.
    private static var axAnnounced = false

    /// Moving around the map, and pointing at things on it.
    enum MapStep: String, CaseIterable {
        case piece, pointer, lens, focus, up, hover, links, lastuse, pointname, moveto, axlist, axpress, pointerpost, rightclick, target, `where`,
            select, back, forward, rings, changeinfo, ringbench, sizes, window, search, found, finds, findclick, findhover, flags, sort, smallfiles,
            labelpoint, labelleave, panelhover, ringat, ringpoint, ringclick, labelclick, volume
    }

    static func runMapStep(_ command: MapStep, _ argument: String, _ model: AppModel) async {
        switch command {
        case .piece:
            // piece /some/folder: where its piece is on the ring now, in points from the window's top left.
            guard let node = resolve(argument, model), let i = model.engine.layout.pieces.firstIndex(where: { $0.node == node }) else {
                print("piece \(argument): not on the ring"); return
            }
            let at = middle(of: model.engine.layout.pieces[i], model)
            print(
                String(
                    format: "piece %@ at %.1f %.1f (ring %.1f %.1f radius %.1f)", argument, at.x, at.y, model.ring.center.x,
                    model.ring.center.y, model.ring.radius))
        case .pointer:
            // pointer x y: the pointer is here now, in points from the window's top left. Quiet and quick, for a pointer
            // moved sixty times a second. Your real pointer doesn't move.
            guard let w = mainWindow, let p = point(in: argument) else { return }
            let at = flipped(p.x, p.y, in: w)
            guard let event = mouseEvent(.mouseMoved, at: at, in: w) else { return }
            let view = w.contentView?.superview?.hitTest(at)
            view?.mouseMoved(with: event)
            if view !== w.contentView { w.contentView?.mouseMoved(with: event) }
        case .lens:
            // As a click on the switcher does it.
            let lens: Lens =
                argument == "changes"
                ? .changes : argument == "freeUp" ? .freeUp : argument == "copies" ? .copies : argument == "backup" ? .backup : .map
            Motion.animate(Motion.switching) { model.setLens(lens) }
        case .focus:
            if let node = resolve(argument, model), model.tree != nil {
                model.zoom(into: node)
            } else {
                print("no such folder: \(argument)")
            }
        case .up:
            model.goUp()
        case .hover:
            if argument.isEmpty {
                model.chart.point(at: nil)
            } else if let node = resolve(argument, model) {
                model.highlight(node: node)
            } else {
                print("no such folder: \(argument)")
            }
        case .links:
            if let node = resolve(argument, model), let tree = model.tree {
                let started = DispatchTime.now()
                let line = Accounting.hoverLine(node, bytes: tree.totals[Int(node)], in: tree)
                print(
                    "links \(argument): \(formatBytes(tree.totals[Int(node)])), \(line ?? "says nothing"), \(String(format: "%.1f", milliseconds(since: started))) ms"
                )
            } else {
                print("no such folder: \(argument)")
            }
        case .lastuse:
            if let node = resolve(argument, model), let tree = model.tree {
                let started = DispatchTime.now()
                let line = LastUse.line(node, in: tree)
                print("last use \(argument): \(line ?? "says nothing"), \(String(format: "%.3f", milliseconds(since: started))) ms")
            } else {
                print("no such folder: \(argument)")
            }
        case .pointname:
            model.pointedThing = resolve(argument, model).map { NamedThing($0) }
        case .moveto:
            guard let w = mainWindow, let p = point(in: argument) else { return }
            let at = flipped(p.x, p.y, in: w)
            guard let event = mouseEvent(.mouseMoved, at: at, in: w) else { return }
            let view = w.contentView?.superview?.hitTest(at)
            print("moveto \(argument): lands on \(viewKind(at: at, in: w, longest: 30))")
            view?.mouseMoved(with: event)
            w.contentView?.mouseMoved(with: event)
            // And as the app's own event loop would hand it out.
            NSApp.sendEvent(event)
            try? await Task.sleep(for: .milliseconds(60))
        case .axlist, .axpress:
            // axlist: everything in the window that can be pressed, as an assistive app would find it. axpress Text: press
            // the first of them whose name has that text in it. This runs the control's own action, as a click on it does,
            // from inside the app: no pointer moves and nothing is asked of the system. It reaches the ring's pieces and
            // the toolbar. The inspector's rows don't show up: SwiftUI only describes those to a reader outside the app.
            guard let w = mainWindow, let top = w.contentView?.superview else { return }
            // SwiftUI only describes its views once something that reads them has said it's there, as VoiceOver does.
            if !axAnnounced {
                axAnnounced = true
                for name in ["AXManualAccessibility", "AXEnhancedUserInterface"] {
                    NSApp.accessibilitySetValue(true as NSNumber, forAttribute: NSAccessibility.Attribute(rawValue: name))
                }
                try? await Task.sleep(for: .milliseconds(600))
            }
            var found: [(name: String, element: NSAccessibilityProtocol)] = []
            var seen = 0
            func walk(_ thing: Any, _ depth: Int) {
                guard depth < 40, seen < 6000, let element = thing as? NSAccessibilityProtocol else { return }
                seen += 1
                let role = element.accessibilityRole()?.rawValue ?? ""
                if role == NSAccessibility.Role.button.rawValue || role == NSAccessibility.Role.checkBox.rawValue {
                    let name = [
                        element.accessibilityLabel(), element.accessibilityTitle(), element.accessibilityValue() as? String,
                        element.accessibilityHelp(),
                    ]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " | ")
                    found.append((name, element))
                }
                for child in element.accessibilityChildren() ?? [] { walk(child, depth + 1) }
            }
            walk(top, 0)
            if command == .axlist {
                print("axlist: \(found.count) pressable of \(seen) elements")
                for one in found.prefix(80) { print("  " + one.name.prefix(110)) }
            } else if let one = found.first(where: { $0.name.localizedCaseInsensitiveContains(argument) }) {
                let done = one.element.accessibilityPerformPress()
                print("axpress \(argument): pressed \"\(one.name.prefix(80))\" \(done ? "" : "(it said no)")")
                try? await Task.sleep(for: .milliseconds(150))
            } else {
                print("axpress \(argument): nothing with that name among \(found.count)")
            }
        case .pointerpost:
            // pointerpost x y: a pointer move handed to this copy of the app alone, through the system's own path for events,
            // so everything that follows the pointer (SwiftUI's hover included) takes it for a real one. The pointer on
            // screen doesn't move. Only when the system already lets this app post events: it's never asked for.
            guard let w = mainWindow, let screen = NSScreen.screens.first, let p = point(in: argument) else { return }
            guard CGPreflightPostEventAccess() else { print("pointerpost \(argument): not allowed to post events, so nothing was sent"); return }
            let global = CGPoint(x: w.frame.minX + p.x, y: screen.frame.height - w.frame.maxY + p.y)
            guard let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: global, mouseButton: .left) else { return }
            move.postToPid(getpid())
            try? await Task.sleep(for: .milliseconds(120))
            print("pointerpost \(argument): sent")
        case .rightclick:
            guard let w = mainWindow, let p = point(in: argument) else { return }
            let at = flipped(p.x, p.y, in: w)
            // An event made this way can't say which button it is, and SwiftUI asks. For as long as this takes, it's the right one.
            guard let button = class_getInstanceMethod(NSEvent.self, #selector(getter: NSEvent.buttonNumber)) else {
                print("right-click \(argument): NSEvent has no buttonNumber")
                return
            }
            let usual = method_getImplementation(button)
            let right: @convention(block) (NSEvent) -> Int = { _ in 1 }
            method_setImplementation(button, imp_implementationWithBlock(right))
            defer { method_setImplementation(button, usual) }
            let opened = firstMenu(
                openedBy: {
                    for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
                        if let event = mouseEvent(type, at: at, in: w, clicks: 1, pressure: 1) { NSApp.sendEvent(event) }
                    }
                },
                then: { menu in
                    print(
                        "right-click \(argument): "
                            + menu.items.map { item in
                                item.isSeparatorItem ? "|" : item.title + (item.keyEquivalent.isEmpty ? "" : " [key]")
                            }.joined(separator: ", "))
                    menu.perform(#selector(NSMenu.cancelTracking), with: nil, afterDelay: 0.05, inModes: [.eventTracking, .common])
                })
            if !opened { print("right-click \(argument): no menu") }
        case .target:
            let pointed = model.pointedThing.map { $0.title ?? $0.nodes.map { model.realName(of: $0) }.joined(separator: ", ") } ?? "nothing"
            print(
                "target \(argument):\(model.actionTarget.nodes.map { model.realName(of: $0) }); pointed at: \(pointed); lit pieces: \(model.engine.litPieces)"
            )
        case .where:
            print(
                "where \(argument): in \(model.realName(of: model.focus)), selected \(model.selected.map { model.realName(of: $0) } ?? "nothing"), \(model.plan.items.count) planned, back \(model.canGoBack), forward \(model.canGoForward), \(model.afterClean?.things.count ?? 0) in the Trash from here"
            )
        case .select:
            model.selected = resolve(argument, model)
            try? await Task.sleep(for: .milliseconds(100))
        case .back:
            model.goBack()
            try? await Task.sleep(for: .milliseconds(400))
        case .forward:
            model.goForward()
            try? await Task.sleep(for: .milliseconds(400))
        case .rings:
            guard let tree = model.tree else { print("rings: no map"); return }
            let start = DispatchTime.now()
            let layout = RingLayout.build(tree: tree, focus: model.focus, colorer: { _ in .zero }, sizes: model.ringSizes)
            let took = milliseconds(since: start)
            // Around the whole disk, ring 0 is the band, and the rings of folders are 1 to n.
            let first: Int32 = model.focus == 0 ? 1 : 0
            let rings = (0..<Int32(layout.rings)).map { k in layout.pieces.filter { $0.ring == first + k } }
            let widths = rings.map { ring in ring.first.map { String(format: "%.0f", ($0.r1 - $0.r0) * RingLayout.typicalRadius) } ?? "-" }
            let edge = rings.last?.map(\.r1).max() ?? 0
            print(
                String(
                    format:
                        "rings: asked %d %@, drawn %d, could fill %d, menu ticks %d and offers up to %d, pieces per ring %@, widths in points %@, outer edge %.4f, %d lips, %.1f ms",
                    model.ringSizes.depth, model.ringSizes.style.rawValue, layout.rings, layout.reach, model.ringsDrawn, model.ringReach,
                    rings.map { String($0.count) }.joined(separator: " "), widths.joined(separator: " "), edge,
                    layout.pieces.filter { $0.deeper > 0 }.count, took))
            // Where the lips are: the middle of each piece, in degrees clockwise from 12 o'clock, and how strong it is.
            let lipped = layout.pieces.filter { $0.deeper > 0 }.sorted { $0.sweep > $1.sweep }.prefix(12)
            if !lipped.isEmpty {
                print(
                    "rings: lips at "
                        + lipped.map { String(format: "%.0f° %.0f%%", $0.midAngle * 180 / .pi, $0.deeper * 100) }.joined(separator: ", "))
            }
            // How far around each ring goes with the most rings there can be, as a share of the first ring.
            let fill = RingLayout.fill(tree: tree, focus: model.focus, parts: tree.parts(model.ringSizes))
            print("rings: at \(RingSizes.most), how far around each goes: " + fill.map { String(format: "%.1f%%", $0 * 100) }.joined(separator: " "))
        case .changeinfo:
            // changeinfo ~/some/folder: over the last day, how it changed, and what grew and shrank inside it, then the
            // same for each thing in it, with each one's place in the tree.
            guard let tree = model.tree, let node = resolve(argument, model) else { print("no such folder: \(argument)"); return }
            let map = AppModel.changeMap(tree: tree, window: .days(1), rules: model.rules, facts: model.facts)
            func line(_ id: UInt32) -> String {
                String(
                    format: "#%u in #%u %@: %+.2f GB, grew %.2f, shrank %.2f", id, tree.nodes[Int(id)].parent, tree.name(id) as NSString,
                    Double(map.value(of: id)) / 1e9, Double(map.amount(id, shrinking: false)) / 1e9, Double(map.amount(id, shrinking: true)) / 1e9)
            }
            print("changeinfo " + line(node))
            var child = tree.nodes[Int(node)].firstChild
            while child != 0 {
                print("  " + line(child))
                child = tree.nodes[Int(child)].nextSibling
            }
        case .ringbench:
            guard let tree = model.tree else { print("ringbench: no map"); return }
            for style in RingStyle.allCases {
                let sizes = RingSizes(depth: model.ringSizes.depth, style: style)
                var times: [Double] = []
                var layout = RingLayout()
                for _ in 0..<20 {
                    let start = DispatchTime.now()
                    layout = RingLayout.build(tree: tree, focus: model.focus, colorer: { _ in .zero }, sizes: sizes)
                    times.append(milliseconds(since: start))
                }
                times.sort()
                print(
                    String(
                        format: "ringbench %@, %@: %.2f ms median, %.2f slowest, %d pieces in %d rings", argument as NSString,
                        style.rawValue as NSString, times[times.count / 2], times.last ?? 0, layout.pieces.count, layout.rings))
            }
        case .sizes:
            guard let tree = model.tree else { print("sizes: no map"); return }
            let trash = model.trashNode(in: tree).map { formatBytes(tree.totals[Int($0)]) } ?? "none"
            let inside = tree.children(model.focus == 0 ? (tree.anchors.first?.id ?? 0) : model.focus).map {
                "\(tree.rawName($0)) \(formatBytes(tree.totals[Int($0)]))"
            }
            print(
                "sizes \(argument): disk \(formatBytes(tree.totals[0])), free \(formatBytes(tree.totals[Int(tree.free)])), trash \(trash), whole \(tree.isWhole), version \(model.treeVersion), "
                    + "pieces \(model.engine.layout.pieces.count); \(inside.joined(separator: ", "))")
        case .window:
            // window 7 is the last week, 0 the last scan, and -365 what's been untouched for a year.
            guard let d = Int(argument), d != .min else { print("window \(argument): needs a number of days"); return }
            model.setChangeWindow(d == 0 ? .lastScan : d < 0 ? .untouched(-d) : .days(d))
        case .search:
            // As typing does: searched once, among what the last search found when the text holds its text.
            model.searchActive = true
            model.searchText = argument
            model.runSearch(typed: true)
        case .found:
            // Searched off the main thread: wait for it.
            let started = CFAbsoluteTimeGetCurrent()
            while model.isSearchRunning, CFAbsoluteTimeGetCurrent() - started < 5 {
                try? await Task.sleep(for: .milliseconds(20))
            }
            try? await Task.sleep(for: .milliseconds(200))
            guard let tree = model.tree else { break }
            print(
                "found on the map: \(model.searchResults.count)" + (model.searchFolderName.map { " in \($0)" } ?? "")
                    + String(format: ", searched in %.1f ms", model.searchMilliseconds))
            for node in model.searchResults.prefix(5) {
                let half = model.pair.map { $0.tree === tree ? ($0.isOnDrive(node) ? " · drive's half" : " · Mac's half") : "" } ?? ""
                print("  \(tree.friendlyPath(node)) · \(formatBytes(tree.totals[Int(node)]))\(half)")
            }
            guard model.searchesSmallFiles else {
                print("small files: not searched")
                break
            }
            guard model.smallFilesGap == nil, let found = model.smallFound else {
                print("small files: \(model.smallFilesGap == .onDrive ? "on the drive's half" : "no catalogue for this map")")
                break
            }
            print("found among small files: \(found.count) in \(String(format: "%.1f", model.smallSearchMilliseconds)) ms")
            for file in found.top.prefix(5) {
                print("  \(file.name) · \(DiskTree.friendly(file.folderPath)) · \(formatBytes(file.bytes))")
            }
        case .finds:
            // The search's list as shown: its title, the first rows with the line under each, the lit row, and the card.
            // Typing starts the search a moment later, off the main thread: wait for it to start, then to end.
            try? await Task.sleep(for: .milliseconds(200))
            let started = CFAbsoluteTimeGetCurrent()
            while model.isSearchRunning, CFAbsoluteTimeGetCurrent() - started < 5 { try? await Task.sleep(for: .milliseconds(20)) }
            guard let tree = model.tree else { break }
            let rows = model.searchRows
            print("finds for \"\(model.searchText)\", keyboard with \(mainWindow?.firstResponder.map { String(describing: type(of: $0)) } ?? "none")")
            print(
                "finds: \(model.searchResults.count) found · \(formatBytes(model.searchBytes))"
                    + (model.searchFolderName.map { " in \($0)" } ?? "") + ", \(rows.count) rows, sorted by \(model.sortBy.rawValue)")
            var lastFolder: String?
            for (i, row) in rows.prefix(8).enumerated() {
                let name: String, folder: String, date: UInt32
                switch row {
                case .map(let node):
                    name = tree.name(node)
                    folder = tree.path(tree.nodes[Int(node)].parent) ?? ""
                    date = tree.newest[Int(node)]
                case .small(let file):
                    name = file.name
                    folder = file.folderPath
                    date = file.modified
                }
                let line = folder == lastFolder ? "(same folder)" : DiskTree.friendly(folder)
                lastFolder = folder
                let lit = row == model.searchCursor ? "▶" : " "
                print("  \(lit) \(i) \(name) · \(line)\(model.sortBy == .date ? " · \(date)" : "")")
            }
            let lit = model.searchCursor.flatMap { rows.firstIndex(of: $0) }.map(String.init) ?? "none"
            let card = (model.look.map { tree.name($0.node) } ?? "closed") + (model.peeking ? " (held open by ⌘)" : "")
            print("  lit: \(lit), card: \(card), keys act on: \(model.actionTarget.nodes.map { tree.name($0) })")
            // Where the card is against the lit row and the list, on the screen, top edges counted down from the screen's top.
            if let w = LookPanel.shared.window, w.isVisible, let screen = w.screen ?? NSScreen.main {
                let top = screen.frame.maxY, card = w.frame
                var line = "  card window: \(Int(card.width))x\(Int(card.height)), top \(Int(top - card.maxY)) to \(Int(top - card.minY))"
                line += LookPanel.shared.besideFind ? ", beside the list" : ", where it was left"
                if let row = model.searchCursor, let place = model.screenPlace(of: row) {
                    line += "; lit row top \(Int(top - place.row.maxY)) to \(Int(top - place.row.minY))"
                    line += ", list's left edge \(Int(place.list.minX)), card's right edge \(Int(card.maxX))"
                }
                print(line)
            }
        case .findclick:
            // findclick 3 is a click on the fourth row of the search's list; findclick 3 2 the second click of a double-click.
            let numbers = argument.split(separator: " ").compactMap { Int($0) }
            let rows = model.searchRows
            guard let at = numbers.first, rows.indices.contains(at) else {
                print("findclick \(argument): no such row")
                break
            }
            model.clickFind(rows[at], clicks: numbers.count > 1 ? numbers[1] : 1)
            try? await Task.sleep(for: .milliseconds(300))
        case .findhover:
            // findhover 2 cmd: the pointer moves onto that row, with ⌘ held or not. The real pointer doesn't move.
            let words = argument.split(separator: " ")
            let rows = model.searchRows
            guard let first = words.first, let at = Int(first), rows.indices.contains(at) else {
                print("findhover \(argument): no such row")
                break
            }
            model.cursorPointer = nil
            model.pointerMoved(onFind: rows[at], command: words.contains("cmd"))
            try? await Task.sleep(for: .milliseconds(300))
        case .flags:
            // flags cmd, flags none: the modifier keys held change, as the app hears it.
            guard let w = mainWindow else { break }
            let flags: NSEvent.ModifierFlags = argument.contains("cmd") ? .command : []
            if let event = NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: w.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)
            {
                NSApp.sendEvent(event)
            }
            try? await Task.sleep(for: .milliseconds(300))
        case .sort:
            // sort name, sort size: as View › Sort By does.
            if let order = SortBy(rawValue: argument) { model.sortBy = order }
            print("sort: \(model.sortBy.rawValue)")
        case .smallfiles:
            if argument == "on" || argument == "off" {
                model.setSearchesSmallFiles(argument == "on")
                print("search small files: \(model.searchesSmallFiles ? "on" : "off")")
            } else {
                let catalogue = model.tree.flatMap(model.catalogue(for:))
                let names =
                    (try? FileManager.default.attributesOfItem(
                        atPath: SmallFiles.namesURL(model.tree?.volumeName ?? "", id: model.tree?.volumeID).path)[.size] as? Int) ?? 0
                let index =
                    (try? FileManager.default.attributesOfItem(
                        atPath: SmallFiles.indexURL(model.tree?.volumeName ?? "", id: model.tree?.volumeID).path)[.size] as? Int) ?? 0
                print(
                    "search small files: \(model.searchesSmallFiles ? "on" : "off"); catalogue for this map: \(catalogue.map { "\($0.files) files" } ?? "none"); names \(formatBytes(UInt64(names))), index \(formatBytes(UInt64(index)))"
                )
            }
        case .labelpoint:
            // labelpoint 2: the pointer arrives on the name around the ring with this number, and moves a little while it's there.
            guard let w = mainWindow, let at = labelPoint(argument, model) else { print("no such name: \(argument)"); return }
            func move(_ x: Double, _ y: Double) {
                let p = flipped(x, y, in: w)
                guard let event = mouseEvent(.mouseMoved, at: p, in: w) else { return }
                w.contentView?.superview?.hitTest(p)?.mouseMoved(with: event)
                model.mapView?.mouseMoved(with: event)
            }
            let label = at.label
            print("name \"\(label.title)\" at \(Int(at.x)),\(Int(at.y)), lands on \(viewKind(at: flipped(at.x, at.y, in: w), in: w, longest: 24))")
            model.chart.pointerOnLabel(piece: label.pieceIndex)
            print("arrived: lit \(model.hover?.title ?? "nothing")")
            move(at.x, at.y)
            try? await Task.sleep(for: .milliseconds(60))
            print("after a small move: lit \(model.hover?.title ?? "nothing")")
            move(at.x + 2, at.y)
            try? await Task.sleep(for: .milliseconds(60))
            print("after another: lit \(model.hover?.title ?? "nothing")")
        case .labelleave:
            // labelleave 2: the pointer goes from that name to empty space beside the ring.
            guard let w = mainWindow, let at = labelPoint(argument, model) else { print("no such name: \(argument)"); return }
            model.chart.pointerLeftLabel(piece: at.label.pieceIndex)
            moveOnMap(to: flipped(8, 400, in: w), in: w, model)
            print("left: lit \(model.hover?.title ?? "nothing")")
        case .panelhover:
            // panelhover 2: the pointer on the row in the inspector for that name, then moving about on the row a little.
            guard let w = mainWindow, let at = labelPoint(argument, model) else { print("no such name: \(argument)"); return }
            model.highlight(node: at.label.node)
            print("on the row for \"\(at.label.title)\": lit \(model.hover?.title ?? "nothing")")
            for nudge in [0.0, 3.0, 6.0] {
                moveOnMap(to: flipped(w.frame.width - 200 + nudge, 500, in: w), in: w, model)
                try? await Task.sleep(for: .milliseconds(60))
                print("  after a move on the row: lit \(model.hover?.title ?? "nothing")")
            }
            model.highlight(node: nil)
            print("off the row: lit \(model.hover?.title ?? "nothing")")
        case .ringat:
            // ringat 90 0.2: the pointer moved onto the ring at this angle in degrees and share of the radius, handed to this
            // copy's ring alone. The pointer on screen doesn't move.
            guard let asked = point(in: argument), let w = mainWindow else { return }
            let p = onRing(angle: asked.x * .pi / 180, radius: asked.y * model.ring.radius, model)
            moveOnMap(to: flipped(p.x, p.y, in: w), in: w, model)
            print("ringat \(argument): lit \(model.hover?.title ?? "nothing")")
        case .ringpoint:
            // The pointer on the biggest piece of the ring itself.
            guard let w = mainWindow, let piece = biggestPiece(model) else { return }
            let spot = middle(of: piece, model)
            let p = flipped(spot.x, spot.y, in: w)
            print("ring: lands on \(viewKind(at: p, in: w, longest: 24))")
            moveOnMap(to: p, in: w, model)
            print("on the ring: lit \(model.hover?.title ?? "nothing")")
        case .ringclick:
            // ringclick 2 2: a double-click on this piece of the ring, counting what can be clicked. `ringclick 2` is one click.
            let numbers = argument.split(separator: " ").map(String.init)
            let pieces = model.engine.layout.pieces.filter { !$0.isSmaller }
            guard let at = Int(numbers.first ?? ""), pieces.indices.contains(at), let tree = model.tree else {
                print("no such piece: \(argument)"); return
            }
            let piece = pieces[at], spot = middle(of: piece, model)
            print("on the ring at \"\(tree.name(piece.node))\", in \(model.displayName(model.focus)), \(model.plan.count) selected")
            await run("press", "\(spot.x) \(spot.y) \(numbers.count > 1 ? numbers[1] : "1")", model)
            try? await Task.sleep(for: .milliseconds(700))
            print(
                "now in \(model.displayName(model.focus)), selected thing \(model.selected.map(model.displayName) ?? "none"), \(model.plan.count) selected"
            )
        case .labelclick:
            // labelclick 2: what a click on that name does. `labelclick 2 2` is the second click of a double-click.
            // `labelclick Containers` clicks the name that says that.
            var words = argument.split(separator: " ").map(String.init)
            let clicks = words.count > 1 ? words.last.flatMap { Int($0) } : nil
            if clicks != nil { words.removeLast() }
            guard let at = labelPoint(words.joined(separator: " "), model) else { print("no such name: \(argument)"); return }
            print("clicking \"\(at.label.title)\", in \(model.displayName(model.focus)), \(model.plan.count) selected")
            model.chart.labelClicked(piece: at.label.pieceIndex, count: clicks ?? 1)
            try? await Task.sleep(for: .milliseconds(700))
            print(
                "now in \(model.displayName(model.focus)), selected thing \(model.selected.map(model.displayName) ?? "none"), \(model.plan.count) selected"
            )
        case .volume:
            if let facts = VolumeFacts.read(path: argument) { model.switchVolume(facts) } else { print("no such disk: \(argument)") }
        }
    }

    /// Somewhere on a name around the ring, by its number among those names.
    private static func labelPoint(_ argument: String, _ model: AppModel) -> (label: SunburstLabel, x: Double, y: Double)? {
        let names = model.chart.labels.filter(\.isAtSide)
        // A number counts the names beside the ring; anything else is a name's own text.
        guard let label = Int(argument).flatMap({ names.indices.contains($0) ? names[$0] : nil }) ?? names.first(where: { $0.title == argument })
        else { return nil }
        return (label, label.position.x + (label.place == .right ? 18 : -18), label.position.y)
    }
}
