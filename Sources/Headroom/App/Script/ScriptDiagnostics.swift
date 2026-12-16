import AppKit
import Foundation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

extension ScriptRunner {
    /// Looking for a new version and putting it in place.
    enum UpdatesStep: String, CaseIterable {
        case checkupdates, installupdate, signedlikethis, updatestate
    }

    static func runUpdatesStep(_ command: UpdatesStep, _ argument: String, _ model: AppModel) async {
        switch command {
        case .checkupdates:
            Updater.shared.checkNow()
            Updater.shared.bringForward()
        case .installupdate:
            if case .available(let release) = Updater.shared.state {
                Updater.shared.install(release)
            } else {
                print("no update to install: \(Updater.shared.state)")
            }
        case .signedlikethis:
            // Whether the updater would take the app at this path.
            print("signed like this app: \(Updater.isSignedLikeThis(URL(fileURLWithPath: argument))) — \(argument)")
        case .updatestate:
            print("update state \(Updater.shared.state)")
            if case .available(let release) = Updater.shared.state {
                print("update window: Headroom \(Updater.name(of: release)) is out. You have \(Updater.currentName(besides: release)).")
            }
        }
    }

    /// With --hide-names: everything the app has ready to show, checked against the real names on this disk. A hit is printed to
    /// be read, because a real folder can have an everyday name.
    static func findLeaks(in model: AppModel) {
        guard let tree = model.tree else { return }
        var real = Set<String>()
        for id in tree.displayNames.keys {
            let raw = tree.rawName(id).lowercased()
            guard raw.count >= 4, !raw.hasPrefix("/") else { continue }
            real.insert(raw)
            real.insert((raw as NSString).deletingPathExtension)
        }
        real.insert(NSUserName().lowercased())
        for volume in model.volumes where !volume.isBoot { real.insert(volume.name.lowercased()) }
        for disk in model.facts.knownDisks { real.insert(disk.lowercased()) }

        // Strings that are never shown: what things are known by, and where they are for doing something with them.
        let unshown: Set<String> = ["id", "command", "bundleID", "appPath", "previewPath", "otherCopiesPath", "extraPaths", "key"]
        var lines: [(place: String, text: String)] = []
        func collect(_ place: String, _ value: Any) {
            if let text = value as? String {
                lines.append((place, text))
                return
            }
            for child in Mirror(reflecting: value).children {
                if let label = child.label, unshown.contains(label) { continue }
                collect(place, child.value)
            }
        }
        // Everything big enough to have a name on screen, and what's right inside it.
        var things = model.flatTop(tree)
        for top in things.prefix(60) { things += tree.children(top).prefix(12) }
        for lens in [Lens.map, .changes, .freeUp] {
            model.setLens(lens)
            collect("list", model.shownRows)
            model.chart.relabel()
            collect("names around the ring", model.chart.labels)
        }
        for window in [ChangeWindow.lastScan, .days(7), .days(30), .untouched(365)] {
            collect(
                "changes", AppModel.changeMap(tree: tree, window: window, rules: model.rules, facts: model.facts).rows(tree: tree, rules: model.rules)
            )
        }
        model.setLens(.map)
        collect("suggestions", model.shownRows)
        collect(
            "boxes", Sections.build(from: Wins.build(tree: tree, rules: model.rules, running: [], facts: model.facts), tree: tree, facts: model.facts)
        )
        collect("copy list", model.listText()?.text ?? "")
        for node in things {
            let thing = NamedThing(node)
            collect("name", [model.displayName(node), model.realName(of: node), tree.friendlyPath(node)])
            collect("menu", model.actions(for: thing).map(\.title))
            collect("delete menu", model.deleteActions(for: thing).map(\.title))
            collect("story", Accounting.story(node, in: tree))
            collect("middle of the ring", Accounting.hoverLine(node, bytes: tree.totals[Int(node)], in: tree) ?? "")
            collect("facts", LookContents.facts(of: node, in: tree) as Any)
            model.copyPath(of: thing)
            collect("tip", model.tip ?? "")
        }
        for query in ["a", "e", "s"] {
            for found in Search.run(query, in: tree).prefix(200) {
                collect("search", [tree.name(found), tree.path(tree.nodes[Int(found)].parent).map(DiskTree.friendly) ?? ""])
            }
        }
        collect("disks", model.volumes.map(\.shownName))

        var seen = Set<String>()
        var hits = 0
        for line in lines {
            let words = line.text.lowercased().split { " /,:;()\"“”›…·\n".contains($0) }.map {
                $0.hasSuffix(".") ? String($0.dropLast()) : String($0)
            }
            for start in words.indices {
                var run = ""
                for end in start..<min(start + 8, words.count) {
                    run += (end == start ? "" : " ") + words[end]
                    if real.contains(run), seen.insert(run + "|" + line.place).inserted {
                        hits += 1
                        print("leak? \"\(run)\" in \(line.place): \(line.text)")
                    }
                }
            }
        }
        print("leaks: looked at \(lines.count) lines against \(real.count) real names, \(hits) to read")
    }

    /// With the display off for a moment, as on a locked screen, a picture can fail. It works when it's back on. True when
    /// the picture is there.
    @discardableResult
    static func picture(of window: NSWindow, to path: String) async -> Bool {
        guard mayTakePictures else { return false }
        for _ in 0..<8 where !FileManager.default.fileExists(atPath: path) {
            photograph(window: window.windowNumber, to: path).waitUntilExit()
            if !FileManager.default.fileExists(atPath: path) { try? await Task.sleep(for: .seconds(1)) }
        }
        return FileManager.default.fileExists(atPath: path)
    }

    /// Pictures come from the window server, so only when Headroom may already record the screen. Asking would put
    /// macOS's question on the screen of whoever is at the Mac, which a check must never do. A copy started with `open` is
    /// an app of its own to macOS, without that permission, so its checks say so and go on without pictures.
    static var mayTakePictures: Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        print("no picture: Headroom isn't allowed to record the screen, and a check never asks")
        return false
    }

    /// A window as the app draws it, into a PNG, with no screen, over the window's own dark colour. What the system draws
    /// for glass and blur comes out flat or not at all in a picture made this way, and the card is drawn inside its glass:
    /// so each layer of glass is passed over and only what it holds is drawn, each part where it is in the window. True
    /// when the picture is written.
    static func drawLayers(of w: NSWindow, to path: String) -> Bool {
        guard let root = w.contentView?.superview, let rootLayer = root.layer, let space = CGColorSpace(name: CGColorSpace.displayP3) else {
            return false
        }
        let scale = w.backingScaleFactor
        let width = Int(root.bounds.width * scale), height = Int(root.bounds.height * scale)
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        context.setFillColor(NSColor(Palette.window).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        func isGlass(_ layer: CALayer) -> Bool {
            let kind = String(describing: type(of: layer))
            return ["Backdrop", "Chameleon", "Portal", "SDF"].contains(where: kind.contains)
        }
        func holdsGlass(_ layer: CALayer) -> Bool { (layer.sublayers ?? []).contains { isGlass($0) || holdsGlass($0) } }
        // A layer drawn on its own, where it is in the window.
        func place(_ layer: CALayer) {
            let o = rootLayer.convert(CGPoint.zero, from: layer), x = rootLayer.convert(CGPoint(x: 1, y: 0), from: layer)
            let y = rootLayer.convert(CGPoint(x: 0, y: 1), from: layer)
            context.saveGState()
            context.concatenate(CGAffineTransform(a: x.x - o.x, b: x.y - o.y, c: y.x - o.x, d: y.y - o.y, tx: o.x, ty: o.y))
            layer.render(in: context)
            context.restoreGState()
        }
        var passed = 0
        func draw(_ layer: CALayer) {
            guard !layer.isHidden, layer.opacity > 0.01 else { return }
            if isGlass(layer) {
                passed += 1
                for sub in layer.sublayers ?? [] { draw(sub) }
            } else if !holdsGlass(layer) {
                place(layer)
            } else {
                // Its own drawing, without what it holds, then each of those in turn.
                let held = layer.sublayers ?? []
                let shown = held.filter { !$0.isHidden }
                for sub in shown { sub.isHidden = true }
                place(layer)
                for sub in shown { sub.isHidden = false }
                for sub in held { draw(sub) }
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The window's root is drawn as the whole picture is, in the context's own space.
        let held = rootLayer.sublayers ?? []
        let shown = held.filter { !$0.isHidden }
        for sub in shown { sub.isHidden = true }
        rootLayer.render(in: context)
        for sub in shown { sub.isHidden = false }
        for sub in held { draw(sub) }
        CATransaction.commit()
        print("  passed over \(passed) layers of glass")
        guard let image = context.makeImage(),
            let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(out, image, nil)
        return CGImageDestinationFinalize(out)
    }

    // MARK: What the steps share

    /// Starts macOS's own tool for photographing one window, with no sound and no shadow.
    nonisolated static func photograph(window number: Int, to path: String) -> Process {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = ["-x", "-o", "-l", String(number), path]
        try? task.run()
        return task
    }
}
