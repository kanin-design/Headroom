import AppKit
import Foundation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

extension ScriptRunner {
    static var meter: MainThreadMeter?

    private static var pacingStarted: CFTimeInterval = 0

    /// What things cost: time, memory, frames.
    enum MeasuringStep: String, CaseIterable {
        case speed, meter, pacing, gpucost, touch, sweep, bench, leaks, format, gpu, headroom, memory, state, pointon, clickon, clickplace, menufor,
            mapkey, stretches, middle, exporttree, palette, glow, modeswitch, viewswitch, pairwait, readypair, memoryshort, labels, names, layers,
            frames, footprint
    }

    static func runMeasuringStep(_ command: MeasuringStep, _ argument: String, _ model: AppModel) async {
        switch command {
        case .speed:
            // How long things take, from the click to the new picture being ready.
            guard let tree = model.tree else { return }
            if let big = model.boxes.max(by: { $0.rows.count < $1.rows.count }) {
                let tick = averageMilliseconds(20) { model.toggle(big) }
                print(String(format: "a tick on \(big.title), \(big.rows.count) things: %.1f ms", tick))
                let point = averageMilliseconds(20) {
                    model.pointing = nil; model.point(at: big)
                }
                print(String(format: "pointing at it: %.1f ms", point))
                model.pointing = nil
            }
            let list = averageMilliseconds(20) { model.refreshShownRows() }
            print(String(format: "the list for this picture: %.1f ms", list))
            let draw = averageMilliseconds(20) { _ = model.chart.makeLayout() }
            print(String(format: "one picture: %.1f ms", draw))
            let facts = model.facts
            let wins = averageMilliseconds(3) { _ = Wins.build(tree: tree, rules: model.rules, running: [], facts: facts) }
            let all = Wins.build(tree: tree, rules: model.rules, running: [], facts: facts)
            let sections = averageMilliseconds(3) { _ = Sections.build(from: all, tree: tree, facts: facts) }
            let left = averageMilliseconds(3) { _ = Leftovers.find(in: tree) }
            print(String(format: "suggestions %.1f ms, sorting them into sections %.1f ms, of which leftovers %.1f ms", wins, sections, left))
        case .meter:
            // meter start, then meter what it was
            if argument == "start" {
                meter = MainThreadMeter()
            } else {
                meter?.report(argument)
                meter = nil
            }
        case .pacing:
            guard let view = model.mapView else { return }
            if argument == "start" {
                view.drawer.beginNotes()
                meter = MainThreadMeter()
                pacingStarted = CACurrentMediaTime()
                return
            }
            // The last frames say when they reached the screen a moment after they're drawn.
            try? await Task.sleep(for: .milliseconds(200))
            print(
                ScriptPacingReport.make(
                    view.drawer.endNotes(), interval: mainWindow?.screen?.minimumRefreshInterval ?? 1.0 / 60, since: pacingStarted, label: argument))
            meter?.report(argument)
            meter = nil
        case .gpucost:
            // The ring as it is now, drawn back to back so the GPU runs at full clock: what a frame costs it. A frame's own
            // GPU time in `pacing` is longer, because a GPU drawing one frame a refresh runs at a low clock.
            guard let view = model.mapView else { print("gpucost: no map"); return }
            let costs = view.drawer.gpuCost(frames: 60, batches: 5).sorted()
            guard let median = costs.isEmpty ? nil : costs[costs.count / 2] else { print("gpucost: nothing drawn"); return }
            print(
                String(
                    format: "gpucost: %.2f ms a frame (median of %d batches of 60, %.2f to %.2f), drawn at %.0f x %.0f", median,
                    costs.count, costs.first ?? 0, costs.last ?? 0, view.drawer.drawableSize.width, view.drawer.drawableSize.height))
        case .touch:
            // So that something outside can tell how far this has got. A file that's there already is left as it is.
            let fd = open(argument, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
            if fd >= 0 { close(fd) } else { print("touch \(argument): \(String(cString: strerror(errno)))") }
        case .sweep:
            // sweep ring 5, sweep panel 5: the pointer travelling over the ring or the inspector for that many seconds, without
            // your real one moving.
            guard let w = mainWindow else { return }
            let parts = argument.split(separator: " ").map(String.init)
            // The last word is how many seconds, when it's a number at all: 3 when it isn't.
            let asked = parts.last.flatMap { Double($0) == nil ? nil : $0 } ?? "3"
            guard let seconds = seconds(asked, for: "sweep") else { return }
            let start = Date()
            var step = 0.0
            var moves = 0
            var busy = 0.0, slowest = 0.0, asking = 0.0
            while Date().timeIntervalSince(start) < seconds {
                step += 1
                let at: NSPoint
                if parts.first == "panel" {
                    at = flipped(w.frame.width - 180, 300 + (step.truncatingRemainder(dividingBy: 40)) * 12, in: w)
                } else {
                    let p = onRing(angle: step * 0.19, radius: model.ring.radius * (0.45 + 0.45 * abs(sin(step * 0.03))), model)
                    at = flipped(p.x, p.y, in: w)
                }
                guard let event = mouseEvent(.mouseMoved, at: at, in: w) else { continue }
                let began = DispatchTime.now()
                if parts.first == "panel" { w.contentView?.mouseMoved(with: event) } else { model.mapView?.mouseMoved(with: event) }
                let took = milliseconds(since: began)
                busy += took
                slowest = max(slowest, took)
                moves += 1
                // Part of each move is asking the window what's under the pointer, timed here on its own.
                let asked = DispatchTime.now()
                _ = w.contentView?.superview?.hitTest(at)
                asking += milliseconds(since: asked)
                try? await Task.sleep(for: .milliseconds(12))
            }
            print(
                String(
                    format: "sweep %@: %d moves, %.2f ms each in the call itself, %.1f ms the slowest; asking what's under the pointer takes %.2f ms",
                    argument, moves, busy / Double(max(moves, 1)), slowest, asking / Double(max(moves, 1))))
        case .bench:
            // What everything costs on this disk, in milliseconds. Nothing here changes anything on disk.
            guard let tree = model.tree else { return }
            func time(_ label: String, rounds: Int = 5, _ body: () -> Void) {
                print(String(format: "bench %-34@ %9.2f ms", label as NSString, averageMilliseconds(rounds, body)))
            }
            let home = NSHomeDirectory()
            let facts = model.facts
            let biggest = model.flatTop(tree).first ?? 0
            let library = tree.find(visible: home + "/Library") ?? biggest
            time("reclaimable, biggest") { _ = Accounting.reclaimable([biggest], in: tree) }
            time("story, biggest") { _ = Accounting.story(biggest, in: tree) }
            time("hover line, biggest") { _ = Accounting.hoverLine(biggest, bytes: tree.totals[Int(biggest)], in: tree) }
            time("the top list") { _ = model.flatTop(tree) }
            time("what's inside, Library") { _ = LookContents.rows(of: library, in: tree) }
            time("facts, Library") { _ = LookContents.facts(of: library, in: tree) }
            time("facts, your files") { _ = LookContents.facts(of: tree.home, in: tree) }
            time("pictures, biggest") { _ = LookContents.media(in: biggest, tree: tree) }
            time("the menu for it") { _ = model.actions(for: NamedThing(biggest)) }
            time("kinds, biggest") { _ = tree.kindBytes(biggest) }
            time("find by path") { _ = tree.find(visible: home + "/Library/Caches") }
            time("search: a", rounds: 3) { _ = Search.run("a", in: tree) }
            time("search: mkv", rounds: 3) { _ = Search.run("mkv", in: tree) }
            time("search: node_modules", rounds: 3) { _ = Search.run("node_modules", in: tree) }
            time("search: ø", rounds: 3) { _ = Search.run("ø", in: tree) }
            time("search: blåbær", rounds: 3) { _ = Search.run("blåbær", in: tree) }
            time("one picture") { _ = model.chart.makeLayout() }
            time("the names around it") { model.chart.relabel() }
            let pieces = model.engine.layout.pieces.count
            let middle = pieces > 0 ? model.engine.layout.pieces[pieces / 2].node : 0
            time("hover on, hover off", rounds: 20) {
                model.chart.point(at: middle); model.chart.point(at: nil)
            }
            time("zoom in and back", rounds: 3) {
                model.zoom(into: biggest); model.go(to: 0)
            }
            time("the list for this picture") { model.refreshShownRows() }
            time("Map to Free Up and back", rounds: 3) {
                model.setLens(.freeUp); model.setLens(.map)
            }
            time("open files", rounds: 3) { _ = OpenFiles.snapshot() }
            func check(_ items: [PlanItem], fresh: Bool = true, thorough: Bool = false) {
                _ = PlanChecks.run(items: items, trueBytes: [:], otherCopy: [:], runningApps: [], fullAccess: true, fresh: fresh, thorough: thorough)
            }
            let one = [
                PlanItem(id: "bench", title: "bench", note: "", tierRaw: Tier.yourCall.rawValue, paths: [home + "/Library"], lastKnownBytes: 0)
            ]
            time("check one thing", rounds: 1) { check(one) }
            time("check one thing, as a clean does", rounds: 1) { check(one, thorough: true) }
            let everything = model.shownRows.filter(\.isPlannable).compactMap { row -> PlanItem? in
                let paths = row.nodes.compactMap { tree.path($0).map(PathMath.visible) }
                return paths.isEmpty
                    ? nil : PlanItem(id: row.id, title: row.title, note: "", tierRaw: row.tier.rawValue, paths: paths, lastKnownBytes: row.bytes)
            }
            print("bench \(everything.count) things could be ticked, \(everything.reduce(0) { $0 + $1.paths.count }) paths")
            time("check them all, first time", rounds: 1) { check(everything) }
            time("check them all, again", rounds: 3) { check(everything) }
            time("check them all, while ticking", rounds: 3) { check(everything, fresh: false) }
            let tops = model.shownRows.filter(\.isPlannable).flatMap(\.nodes)
            print("bench \(tops.count) nodes in those")
            time("what they'd free", rounds: 3) { _ = Accounting.effect(of: tops, except: [], in: tree) }
            let effect = Accounting.effect(of: tops, except: [], in: tree)
            time("the disk as it'd be after", rounds: 3) { _ = AfterPlan(tree: tree, ids: tops, excluded: [], effect: effect) }
            time("the other copies of each", rounds: 1) { for row in model.shownRows { _ = Accounting.otherCopies(of: row.nodes, in: tree) } }
            if let volume = model.volume {
                time("save the map", rounds: 1) { TreeCache.save(tree, for: volume, rules: model.rules) }
                time("read the saved map", rounds: 3) { _ = TreeCache.load(for: volume, rules: model.rules) }
            }
            time("gather facts, afresh", rounds: 1) { _ = Facts.gather(tree: tree, running: [], fullAccess: true, reusing: nil) }
            time("gather facts, again", rounds: 2) { _ = Facts.gather(tree: tree, running: [], fullAccess: true, reusing: facts) }
            time("newest change, 40,000 files", rounds: 1) { _ = Walker.newestChange(in: home + "/Library", limit: 40_000) }
            time("size of ~/Media", rounds: 3) { _ = Walker.size(of: home + "/Media") }
            time("size of ~/dev", rounds: 1) { _ = Walker.size(of: home + "/dev") }
            time("size of ~/Library", rounds: 1) { _ = Walker.size(of: home + "/Library") }
            time("suggestions", rounds: 3) { _ = Wins.build(tree: tree, rules: model.rules, running: [], facts: facts) }
            let all = Wins.build(tree: tree, rules: model.rules, running: [], facts: facts)
            time("sorting them into boxes", rounds: 3) { _ = Sections.build(from: all, tree: tree, facts: facts) }
            time("changes map", rounds: 3) { _ = ChangeMap(tree: tree, window: model.changeWindow) }
            time("untouched for a year", rounds: 3) {
                _ = AppModel.changeMap(tree: tree, window: .untouched(365), rules: model.rules, facts: model.facts)
            }
            // What you've used lately counts as touched, so it has to be found on the map.
            let known = model.facts
            let since = Date().addingTimeInterval(-91 * 86_400)
            let apps = known.apps.filter { $0.isRunning || ($0.newestSign ?? .distantPast) >= since }.count
            let watched = known.plexFiles.values.filter { ($0.lastViewed ?? .distantPast) >= since }.count
            let played = known.games.filter { ($0.lastPlayed ?? .distantPast) >= since }.count
            let opened = known.lastOpened.values.filter { $0 >= since }.count
            let found = ChangeMap.usedRecently(known, in: tree, days: 91).count
            print(
                "used in the last 3 months: \(apps) apps, \(watched) watched, \(played) played, \(opened) opened; \(found) of them found on the map")
        case .leaks:
            findLeaks(in: model)
        case .format:
            // format wide|narrow|auto: the picture on screen in one format, for comparing them.
            MapHostView.forcedFormat =
                argument == "wide" ? SunburstRenderer.outputFormat : argument == "narrow" ? SunburstRenderer.narrowOutputFormat : nil
            model.mapView?.startAnimating()
            try? await Task.sleep(for: .milliseconds(400))
        case .gpu:
            // What the GPU holds for the ring, texture by texture.
            print("gpu \(model.engine.allocations())")
        case .headroom:
            // How far above white this screen can go now, and at most: what the picture's format has to hold.
            if let screen = mainWindow?.screen {
                print(
                    "headroom now \(screen.maximumExtendedDynamicRangeColorComponentValue), at most \(screen.maximumPotentialExtendedDynamicRangeColorComponentValue), reference \(screen.maximumReferenceExtendedDynamicRangeColorComponentValue)"
                )
            }
        case .memory:
            // memory label: how much memory the app is using now, and the most it has used so far.
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            if result == KERN_SUCCESS {
                print(
                    String(
                        format: "memory %@: %.0f MB now, %.0f MB at most", argument, Double(info.phys_footprint) / 1e6,
                        Double(info.ledger_phys_footprint_peak) / 1e6))
            }
        case .state:
            // state label: one line saying what's on screen and selected, for checking what an action did.
            let pair = model.pair.flatMap { $0.tree === model.tree ? $0 : nil }
            let shown = pair.map { $0.realFolder == 0 ? "both disks" : "both disks at \($0.folderName)" } ?? model.realName(of: model.focus)
            let side =
                pair.map { p in model.focus == 0 ? "" : model.focus == p.macSide ? " (Mac half)" : model.focus == p.driveSide ? " (drive half)" : "" }
                ?? ""
            print(
                "state \(argument) | \(model.mode.title) | \(model.view.title) | in \(shown)\(side) | inspector \(model.selected.map { model.realName(of: $0) } ?? "nothing") | free up \(model.plan.items.count) | backup \(model.backup.items.count) | card \(model.look.map { model.realName(of: $0.node) } ?? "closed") | tip \(model.tip ?? "none")"
            )
        case .pointon, .clickon:
            // pointon path, clickon path [clicks]: the pointer on that thing's piece, and a click there, as the mouse makes them.
            let words = argument.split(separator: " ").map(String.init)
            let clicks = command == .clickon && words.count > 1 ? words.last.flatMap { Int($0) } : nil
            let path = clicks == nil ? argument : words.dropLast().joined(separator: " ")
            guard let w = mainWindow, let view = model.mapView, let node = resolve(path, model),
                let i = model.engine.layout.pieces.firstIndex(where: { $0.node == node })
            else { print("\(command.rawValue) \(path): not on the ring"); return }
            let spot = middle(of: model.engine.layout.pieces[i], model), at = flipped(spot.x, spot.y, in: w)
            func event(_ type: NSEvent.EventType, _ count: Int) -> NSEvent? { mouseEvent(type, at: at, in: w, clicks: count, pressure: 1) }
            if let moved = event(.mouseMoved, 0) { view.mouseMoved(with: moved) }
            try? await Task.sleep(for: .milliseconds(150))
            if command == .clickon {
                for count in 1...clickCount(clicks ?? 1, for: command.rawValue) {
                    if let down = event(.leftMouseDown, count), let up = event(.leftMouseUp, count) {
                        view.mouseDown(with: down)
                        view.mouseUp(with: up)
                    }
                }
                try? await Task.sleep(for: .milliseconds(900))
            }
        case .clickplace:
            // clickplace middle | empty | smaller | free | machalf: a click on the middle of the ring, away from it, on the first
            // "smaller items", on free space, or on the Mac's half.
            guard let w = mainWindow, let view = model.mapView else { return }
            let pieces = model.engine.layout.pieces
            var point: CGPoint?
            switch argument {
            case "middle": point = model.ring.center
            case "empty": point = CGPoint(x: 12, y: w.frame.height - 80)
            default:
                let found: Int?
                switch argument {
                case "smaller": found = pieces.firstIndex { $0.isSmaller && $0.ring > 0 }
                case "free": found = model.tree.flatMap { tree in pieces.firstIndex { $0.node == tree.free } }
                case "machalf": found = model.pair.flatMap { pair in pieces.firstIndex { $0.node == pair.macSide } }
                case "drivehalf": found = model.pair.flatMap { pair in pieces.firstIndex { $0.node == pair.driveSide } }
                default: found = nil
                }
                if let found {
                    point = middle(of: pieces[found], model)
                    if argument == "smaller", let tree = model.tree { print("clickplace smaller: in \(tree.name(pieces[found].node))") }
                }
            }
            guard let point else { print("clickplace \(argument): none"); return }
            let at = flipped(point.x, point.y, in: w)
            for type in [NSEvent.EventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                guard let e = mouseEvent(type, at: at, in: w, clicks: 1, pressure: 1) else { continue }
                switch type {
                case .mouseMoved: view.mouseMoved(with: e)
                case .leftMouseDown: view.mouseDown(with: e)
                default: view.mouseUp(with: e)
                }
            }
            try? await Task.sleep(for: .milliseconds(900))
        case .menufor:
            // menufor path: the items of that thing's right-click menu on the ring, without showing it.
            guard let node = resolve(argument, model), let thing = model.thing(onRing: node), let menu = model.menu(for: thing) else {
                print("menufor \(argument): no menu"); return
            }
            print("menufor \(model.realName(of: node)): " + menu.items.map { $0.isSeparatorItem ? "|" : $0.title }.joined(separator: ", "))
        case .mapkey:
            // mapkey 49 [shift] [cmd]: a key pressed while the ring has the keyboard, given to the ring's view alone, so no window
            // comes forward. 49 is Space, 53 Escape, 51 Delete.
            let words = argument.split(separator: " ")
            guard let w = mainWindow, let view = model.mapView, let first = words.first, let code = UInt16(first) else { return }
            var flags: NSEvent.ModifierFlags = []
            if words.contains("shift") { flags.insert(.shift) }
            if words.contains("cmd") { flags.insert(.command) }
            if let event = keyDown(code, typing: code == 49 ? " " : "", flags: flags, in: w) { view.keyDown(with: event) }
            try? await Task.sleep(for: .milliseconds(600))
        case .stretches:
            // stretches /some/folder: each piece the folder is drawn as, where it is in points, and what's first over it.
            guard let tree = model.tree, let node = resolve(argument, model) else { print("stretches \(argument): no such folder"); return }
            let pieces = model.engine.layout.pieces
            for (i, p) in pieces.enumerated() where p.node == node {
                let at = middle(of: p, model)
                let over = i + 1 < pieces.count && pieces[i + 1].parent == Int32(i) ? tree.name(pieces[i + 1].node) : "nothing"
                print(
                    String(
                        format: "stretch %d of %@: %.0f°-%.0f°, at %.1f %.1f, %@, colour %.2f %.2f %.2f, first over it %@", i, argument,
                        Double(p.a0) * 180 / .pi, Double(p.a1) * 180 / .pi, at.x, at.y, formatBytes(p.size), p.color.x, p.color.y,
                        p.color.z, over))
            }
        case .middle:
            // What the middle of the ring says now, and what's under the pointer.
            print("middle \(argument): says \(model.hoverShown?.title ?? "nothing"), pointer on \(model.hover?.title ?? "nothing")")
        case .exporttree:
            // exporttree /path/out.json: the disk as read, for another program to draw: every folder and file of at least
            // 1/200,000 of the disk, with the rest of each folder only counted. Read-only.
            guard let tree = model.tree else { print("no tree"); return }
            let least = max(tree.capacityBytes / 200_000, 1)
            var count = 0
            func node(_ id: UInt32, depth: Int) -> [String: Any] {
                let n = tree.nodes[Int(id)]
                let role =
                    n.has(NodeFlag.free)
                    ? "free"
                    : n.has(NodeFlag.hidden)
                        ? "unreadable"
                        : n.has(NodeFlag.synthetic) ? "system" : "item"
                var out: [String: Any] = [
                    "n": id == 0 ? tree.volumeName : tree.name(id), "s": tree.totals[Int(id)],
                    "f": n.has(NodeFlag.directory) || n.has(NodeFlag.synthetic) ? 1 : 0, "r": role,
                ]
                count += 1
                let kids = tree.children(id)
                let shown = depth < 14 ? kids.filter { tree.totals[Int($0)] >= least } : []
                if !shown.isEmpty { out["c"] = shown.sorted { tree.totals[Int($0)] > tree.totals[Int($1)] }.map { node($0, depth: depth + 1) } }
                if kids.count > shown.count { out["o"] = kids.count - shown.count }
                return out
            }
            let root: [String: Any] = [
                "volume": tree.volumeName, "capacity": tree.capacityBytes, "free": tree.freeBytes,
                "root": node(0, depth: 0),
            ]
            if let data = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: argument))
                print("exported \(count) nodes, \(data.count / 1024) KB")
            }
        case .palette:
            // palette cool: the map in one of SunburstKit's palettes, by id.
            guard let palette = SunburstPalette.all.first(where: { $0.id == argument }) else { print("no palette \(argument)"); return }
            model.palette = palette
        case .glow:
            // glow off, glow on.
            model.showsGlow = argument != "off"
        case .modeswitch:
            // The switch between Free Up and Backup as the toolbar makes it, timed on the main thread: how long the window
            // doesn't answer.
            let began = DispatchTime.now()
            Motion.animate(Motion.switching) { model.setMode(model.mode == .freeUp ? .backup : .freeUp) }
            print(String(format: "modeswitch to %@: %.2f ms in the call", model.mode.title, Self.milliseconds(since: began)))
        case .viewswitch:
            // viewswitch copies: the same for the switch between Map, Changes and Copies.
            guard let view = Lens(rawValue: argument), !view.isAction else { print("viewswitch: no view called \(argument)"); return }
            let began = DispatchTime.now()
            Motion.animate(Motion.switching) { model.setView(view) }
            print(String(format: "viewswitch to %@: %.2f ms in the call", view.title, Self.milliseconds(since: began)))
        case .pairwait:
            // Waits, up to 20 s, until Backup's both-disks picture is made ahead.
            let began = DispatchTime.now()
            while model.readyPairCount == nil, Self.milliseconds(since: began) < 20_000 { try? await Task.sleep(for: .milliseconds(50)) }
            let made = model.readyPairCount.map { "made, \($0) things" } ?? "not made"
            print(String(format: "pairwait: %@ after %.0f ms", made, Self.milliseconds(since: began)))
        case .readypair:
            // Whether Backup's both-disks picture is made ahead, and how big it is.
            print("readypair: " + (model.readyPairCount.map { "made, \($0) things" } ?? "not made"))
        case .memoryshort:
            // What happens when macOS says memory is short, without making it short: what was made ahead is let go.
            model.releaseUnusedMemory()
        case .labels:
            // Each name on the ring, where it is, and the ways its piece's name can be written. First how many, whether they're
            // shown or waiting for the ring, and how many are inside pieces.
            let layout = model.engine.layout
            let inside = model.chart.labels.filter { "\($0.place)".hasPrefix("inside") || "\($0.place)".hasPrefix("along") }.count
            print(
                "labels \(argument): \(model.chart.labels.count) names, \(inside) inside, \(model.chart.labelsVisible ? "shown" : "hidden"), "
                    + "view \(model.view.rawValue), names for \(model.labelLens.rawValue)")
            for label in model.chart.labels {
                let full = label.pieceIndex < layout.pieces.count ? model.displayName(layout.pieces[label.pieceIndex].node) : "?"
                print("label \(label.place) \(label.title) | forms \(model.chart.nameForms(ofPiece: label.pieceIndex, full: full))")
            }
        case .names:
            // names off, names on: the names around the ring hidden or shown, to tell what they cost.
            model.chart.showsLabels = argument != "off"
        case .layers:
            // The window's layers that hold a drawing of their own, biggest first: what's redrawn whole when anything in it
            // changes.
            guard let root = mainWindow?.contentView?.superview?.layer else { print("no layers"); return }
            var found: [(area: CGFloat, line: String)] = []
            var count = 0
            func walk(_ layer: CALayer, depth: Int) {
                count += 1
                let size = layer.bounds.size
                if layer.contents != nil || !(layer.sublayers?.isEmpty == false) {
                    let name = String(describing: type(of: layer))
                    let at = layer.convert(layer.bounds, to: root)
                    found.append(
                        (
                            size.width * size.height,
                            String(
                                format: "%@ %.0f × %.0f at %.0f, %.0f%@", name, size.width, size.height,
                                at.minX, at.minY, layer.contents == nil ? "" : " drawn")
                        ))
                }
                for sub in layer.sublayers ?? [] { walk(sub, depth: depth + 1) }
            }
            walk(root, depth: 0)
            print("layers \(argument): \(count) in all")
            for item in found.sorted(by: { $0.area > $1.area }).prefix(max(Int(argument.split(separator: " ").last ?? "") ?? 25, 0)) {
                print("  " + item.line)
            }
        case .frames:
            print("frames drawn \(argument): \(model.mapView?.framesDrawn ?? -1), ring at \(model.engine.placeNow)")
        case .footprint:
            // What the memory is made of, by the tool macOS has for it.
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/footprint")
            process.arguments = [String(ProcessInfo.processInfo.processIdentifier)]
            let pipe = Pipe()
            process.standardOutput = pipe
            try? process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            print(String(decoding: data, as: UTF8.self))
        }
    }

    /// How long `body` takes, in milliseconds: the average over this many rounds.
    private static func averageMilliseconds(_ rounds: Int, _ body: () -> Void) -> Double {
        let start = DispatchTime.now()
        for _ in 0..<rounds { body() }
        return milliseconds(since: start) / Double(rounds)
    }

    /// What a refresh costs and whether it comes out as a full read does. Between the two, the disk carries on changing, so
    /// what differs is listed where it starts, to tell a busy folder from a mistake.
    nonisolated static func compareRefresh(
        of tree: DiskTree, volume: VolumeFacts, journal: ChangeJournal.Watcher, rules: RuleBook,
        fullAccess: Bool
    ) -> String {
        guard let facts = VolumeFacts.read(path: volume.mountPath) else { return "refreshcheck: no disk" }
        var out: [String] = []
        let asked = DispatchTime.now()
        guard let place = tree.journal, let taken = journal.take(from: place) else { return "refreshcheck: the journal lost track" }
        let askedFor = seconds(since: asked)
        let refresh = DiskScan(facts: facts, rules: rules, fullAccess: fullAccess)
        guard refresh.refresh(from: tree, changes: taken.changes, place: taken.next) else { return "refreshcheck: the refresh said no" }
        var folders = 0
        for i in 0..<tree.count where tree.nodes[i].has(NodeFlag.directory) { folders += 1 }
        let started = DispatchTime.now()
        refresh.run(mode: .full)
        out.append(
            String(
                format:
                    "refresh %.2f s, after asking the journal for %.3f s: %d folders changed, %d with everything under; read %d of %d folders again, surprised: %@",
                seconds(since: started), askedFor, taken.changes.folders.count, taken.changes.everythingUnder.count, refresh.foldersToRead, folders,
                refresh.surprised ? "yes" : "no"))
        out.append("  read again: " + refresh.whyRead)
        guard !refresh.surprised else { return out.joined(separator: "\n") }
        let a = refresh.tree
        let saveStart = DispatchTime.now()
        TreeCache.save(a, for: facts, rules: rules)
        let saved = seconds(since: saveStart)
        let loadStart = DispatchTime.now()
        let loaded = TreeCache.load(for: facts, rules: rules)
        let size = (try? FileManager.default.attributesOfItem(atPath: TreeCache.url(for: facts).path)[.size] as? Int) ?? 0
        out.append(
            String(
                format: "saved map %.1f MB, saved in %.2f s, read back in %.2f s%@", Double(size) / 1e6, saved, seconds(since: loadStart),
                loaded == nil ? ", but it didn't read back" : ""))
        let full = DiskScan(facts: facts, rules: rules, fullAccess: fullAccess)
        let fullStart = DispatchTime.now()
        full.run(mode: .full)
        out.append(String(format: "full read %.2f s", seconds(since: fullStart)))
        let b = full.tree

        // The same path has the same key in both.
        let keysA = vmAlloc(UInt64.self, max(a.count, 1)), keysB = vmAlloc(UInt64.self, max(b.count, 1))
        defer { vmFree(keysA, max(a.count, 1)); vmFree(keysB, max(b.count, 1)) }
        History.fillKeys(tree: a, into: keysA)
        History.fillKeys(tree: b, into: keysB)
        var inB = [UInt64: UInt32](minimumCapacity: b.count)
        for i in 0..<b.count { inB[keysB[i]] = UInt32(i) }
        let differs = Mapped<Bool>(count: a.count)
        var differing = 0, missing = 0
        for i in 0..<a.count {
            guard let j = inB[keysA[i]] else { differs[i] = true; missing += 1; continue }
            if a.totals[i] != b.totals[Int(j)] || a.totalFiles[i] != b.totalFiles[Int(j)] { differs[i] = true; differing += 1 }
        }
        var sources: [(id: UInt32, change: Int64)] = []
        for i in 0..<a.count where differs[i] {
            var inside = false
            var c = a.nodes[i].firstChild
            while c != 0 { if differs[Int(c)] { inside = true; break }; c = a.nodes[Int(c)].nextSibling }
            if inside { continue }
            let other = inB[keysA[i]].map { Int64(b.totals[Int($0)]) } ?? 0
            sources.append((UInt32(i), Int64(a.totals[i]) - other))
        }
        let total = Int64(a.totals[0]) - Int64(b.totals[0])
        out.append(
            "differences: \(differing) nodes add up differently, \(missing) only in the refresh, \(b.count - (a.count - missing)) only in the read; whole disk \(total) bytes; \(sources.count) places they start"
        )
        for source in sources.sorted(by: { abs($0.change) > abs($1.change) }).prefix(12) {
            out.append(
                "  \(source.change > 0 ? "+" : "")\(formatBytes(UInt64(abs(source.change)))) \(source.change < 0 ? "less" : "more") in the refresh: \(a.friendlyPath(source.id))"
            )
        }
        let rowA = a.statRow(0), rowB = b.statRow(0)
        out.append("whole disk by kind and date, refresh: \((0..<DiskTree.statStride).map { String(rowA[$0]) }.joined(separator: " "))")
        out.append("whole disk by kind and date, read:    \((0..<DiskTree.statStride).map { String(rowB[$0]) }.joined(separator: " "))")
        out.append("links \(a.links.count) and \(a.singleLinks.count) single in the refresh, \(b.links.count) and \(b.singleLinks.count) in the read")
        return out.joined(separator: "\n")
    }
}
