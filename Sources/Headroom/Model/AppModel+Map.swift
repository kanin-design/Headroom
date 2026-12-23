import AppKit
import Observation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

@MainActor
final class MapWork {
    var nameCache: [UInt32: String] = [:]
    /// The chains last worked out, with the map they're of (kept in them) and how many times it had been edited by hand.
    var madeChains: (chains: FolderChains, edits: Int)?
    var hoverLetGo: Task<Void, Never>?
    var hoverPending: Task<Void, Never>?
    var hoverShownAt = 0.0
    var storyTask: Task<Void, Never>?
    var linksTask: Task<Void, Never>?
    var zoomedAt = Date.distantPast
    /// The file the last click landed on, so that a second click can open that file and no other.
    var clickedFile: UInt32?
    /// The Map view's colours for the picture on screen, so the list on the right can match the ring.
    var ringColours: RingColours?
    let colourMemory = ColourMemory()
}

extension AppModel {
    // MARK: Drawing

    func relayout(_ transition: RingTransition) {
        // What's under the pointer says something different in another view: it's said again with the new picture.
        refreshRing(transition, repoint: true)
        if view == .copies { refreshCopyGroups() }
        refreshStory()
    }

    /// The ring drawn again for what's on screen now: the disk, or what it will be while ⌥ is held, in this view's colours,
    /// with the mode's selection striped. It moves from the last picture as `transition` says, or as `move` says when the
    /// folder in the middle changed. With `repoint`, what's pointed at is said again: it means something else now.
    func refreshRing(_ transition: RingTransition, move: SunburstMove? = nil, repoint: Bool = false) {
        guard let tree else { return }
        let chains = shownChains()
        // A folder collapsed into another has no piece of its own: you're in the one it's drawn as.
        if let chains, chains.drawn(focus) != focus { focus = chains.drawn(focus) }
        let after = previewingAfter ? planNumbers.after : nil
        // Whatever the view, the ring stripes what the mode has selected.
        let planned = mode == .backup ? backupPlanned() : plannedTest()
        chart.change(transition) {
            chart.tree = MapTree(tree, after: after, chains: chains)
            // On both disks, Backed Up colours by where things are, so a folder's stretches show their place's colour.
            chart.parts = tree.parts(ringSizes, byPlace: showsPair && view == .copies, by: sortBy)
            chart.isMarked = after == nil ? planned : nil
            chart.calmsTinyPieces = view == .map || showsPair
            if repoint { chart.refreshPointer() }
            if let move {
                chart.setFocus(focus, move)
            } else if chart.focus != focus {
                chart.setFocus(focus, .plain(transition))
            }
        }
        // The picture on screen, rather than the one while ⌥ is held, sets what the Rings menu offers.
        if after == nil {
            let layout = engine.layout
            if ringsDrawn != layout.rings { ringsDrawn = layout.rings }
            if ringReach != layout.reach { ringReach = layout.reach }
        }
        // Both disks for where you are, ready for when Backup is chosen.
        if mode == .freeUp { prepareBothDisks() }
    }

    /// Which view's names go around the ring: both of Backup's sides, and its Copies, are named as the map is.
    var labelLens: Lens { showsPair || (view == .copies && mode == .backup) ? .map : view }

    /// The ring for the disks this window shows, with what Headroom does its own way. It asks the model what it needs when it
    /// needs it, so nothing here is set again as the view or the mode changes.
    func makeChart() -> SunburstChart<MapTree> {
        let chart = SunburstChart(
            tree: MapTree.empty, name: { [weak self] in self?.ringName($0) ?? "" }, sizeText: formatBytes,
            engine: engine, appears: false)
        chart.colours = { [weak self] tree, _ in self?.colorer(tree.disk) ?? { _ in .zero } }
        chart.showsGlow = showsGlow
        chart.namer = HeadroomNames(model: self)
        chart.lighting = { [weak self] node in self?.lighting(pointingAt: node) }
        chart.onPoint = { [weak self] pointed in self?.pointed(at: pointed) }
        chart.onClick = { [weak self] click in self?.handle(click) ?? false }
        chart.onBack = { [weak self] in
            self?.goUp()
            return true
        }
        chart.onKey = { [weak self] event in self?.mapKey(event) ?? false }
        chart.menu = { [weak self] node in
            guard let self, let thing = self.thing(onRing: node) else { return nil }
            return self.menu(for: thing)
        }
        // ⌘-click copies the name of what's under it, and that's all it does.
        chart.onCommandClick = { [weak self] node in
            if let self, let thing = self.thing(onRing: node) { self.copyName(of: thing) }
        }
        // The map reaches under the toolbar, so along the top and on empty background it moves the window. It has the
        // keyboard from the start, so Esc and Space simply work.
        chart.movesWindow = true
        chart.takesKeyboardFocus = true
        // To VoiceOver the map is a group of what's in the folder you're in, biggest first, each with its size and its share
        // of the folder. Pressing one does what a click does: a folder opens, a file is selected.
        chart.accessibilityKind = UIText.VoiceOver.diskMap
        chart.accessibilityTitle = { [weak self] in
            guard let self else { return UIText.VoiceOver.diskMapUntitled }
            return UIText.VoiceOver.mapTitle(self.focus == 0 ? self.volume?.shownName : self.ringName(self.focus))
        }
        chart.describe = { [weak self] piece, share in
            (self?.displayName(piece: piece) ?? "", UIText.VoiceOver.piece(formatBytes(piece.size), Int((share * 100).rounded())))
        }
        chart.labelInsets = Self.labelInsets(ring)
        chart.calm = calmForView
        chart.glow = glowForView
        chart.place(center: ring.center, radius: ring.radius, size: CGSize(width: ring.mapWidth, height: ring.windowHeight))
        return chart
    }

    /// Whether both sides of Backup are what's on screen.
    var showsPair: Bool { pair != nil && pair?.tree === tree }

    private func colorer(_ tree: DiskTree) -> RingLayout.Colorer {
        // Both disks: in Backed Up, where each thing is; in Map, the map's own colours on both halves.
        if let pair, pair.tree === tree { return view == .copies ? { pair.colour($0) } : mirroredColorer(pair) }
        // Backed Up with no drive to compare with is the map.
        switch view == .copies && mode == .backup ? Lens.map : view {
        case .map, .freeUp, .backup:
            let colours = RingColours(tree: tree, focus: focus, memory: mapWork.colourMemory, palette: palette)
            mapWork.ringColours = colours
            return { colours.lab($0).linearP3 }
        case .changes:
            guard let changes else { return Lenses.kindColorer(tree: tree) }
            return Lenses.changeColorer(tree: tree, changes: changes)
        case .copies:
            guard let copies, copies.scanID == tree.scanID else { let quiet = Palette.quiet.linearP3; return { _ in quiet } }
            return Lenses.copiesColorer(map: copies, tree: tree)
        }
    }

    /// Each thing on both halves in the colour its copy in the map has, so the Mac's half looks as the map does and the same
    /// thing on the drive looks the same. What the Mac doesn't have takes its folder's colour.
    private func mirroredColorer(_ pair: PairPicture) -> RingLayout.Colorer {
        guard let real = bareTree, Int(pair.realFolder) < real.count else { return { pair.colour($0) } }
        let colours = RingColours(tree: real, focus: pair.realFolder, memory: mapWork.colourMemory, palette: palette)
        let nodes = pair.tree.nodes
        return { node in
            if node == pair.macSide || node == pair.driveSide || node == 0 { return pair.colour(node) }
            var at = node
            var colour = SIMD3<Float>(0.24, 0.25, 0.29)
            while at != 0, at != pair.macSide, at != pair.driveSide {
                if let r = pair.realOf[at] { colour = colours.lab(r).linearP3; break }
                if let other = pair.counterpart(at), let r = pair.realOf[other] { colour = colours.lab(r).linearP3; break }
                at = nodes[Int(at)].parent
            }
            return pair.dimmed(colour, node)
        }
    }

    /// A row's dot in the panel: the same colour as its piece on the ring.
    func mapColor(_ node: UInt32) -> Lab? { mapWork.ringColours?.lab(node) }

    func setRing(_ geometry: RingGeometry) {
        guard geometry != ring else { return }
        ring = geometry
        let insets = Self.labelInsets(geometry)
        if chart.labelInsets != insets { chart.labelInsets = insets }
        chart.place(center: geometry.center, radius: geometry.radius, size: CGSize(width: geometry.mapWidth, height: geometry.windowHeight))
    }

    /// Where names around the ring may go: below the toolbar, and above the drive row at the bottom, kept clear.
    private static func labelInsets(_ ring: RingGeometry) -> EdgeInsets {
        EdgeInsets(top: ring.top + 18, leading: 0, bottom: 26 + DriveRow.height + 14, trailing: 0)
    }

    /// Works out the link story for what the panel is showing. It takes a moment, so it never holds up the zoom.
    func refreshStory() {
        mapWork.storyTask?.cancel()
        guard let tree, !tree.links.isEmpty else { story = nil; return }
        let node = selected ?? focus
        guard node != 0, Int(node) < tree.count, !tree.nodes[Int(node)].has(NodeFlag.synthetic) else { story = nil; return }
        // Only the last one asked for is wanted: moving through folders quickly doesn't leave a pass over every link on the
        // disk running for each one passed.
        mapWork.storyTask = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) { Accounting.story(node, in: tree) }
            let found = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            guard let self, !Task.isCancelled, self.tree === tree, (self.selected ?? self.focus) == node else { return }
            self.story = found
        }
    }

    // MARK: Names

    /// A piece's name, as you'd say it: the app's name for a cache.
    func displayName(_ node: UInt32) -> String {
        if let cached = mapWork.nameCache[node] { return cached }
        guard let tree, Int(node) < tree.count else { return "" }
        let n = tree.nodes[Int(node)]
        var name = tree.name(node)
        if n.has(NodeFlag.ruleRoot), rules.rule(n.rule).namedByBundleID {
            name = UIText.RingNames.appCache(Wins.cacheOwner(forFolder: name))
        }
        // The names already live in the tree. Keep only a working set for labels and repeated hovers.
        if mapWork.nameCache.count >= 4096 { mapWork.nameCache.removeAll(keepingCapacity: true) }
        mapWork.nameCache[node] = name
        return name
    }

    func displayName(piece p: Piece) -> String {
        guard tree != nil else { return "" }
        return p.isSmaller ? UIText.Middle.smallerItems : ringName(p.node)
    }

    /// A folder's name on the ring. Collapsed with the folders it's nearly all of, it's named with the last of them too:
    /// "storyboard › boards", or "LLM › … › 78" with folders in between.
    func ringName(_ node: UInt32) -> String {
        guard let links = shownChains()?.chain(node)?.links, let last = links.last else { return displayName(node) }
        return UIText.Middle.chain(displayName(node), displayName(last), between: links.count - 1)
    }

    /// The folders the ring draws collapsed, with View › Compact Folders on: on the map, once it's whole. Worked out
    /// once for each version of the map.
    func shownChains() -> FolderChains? {
        guard compactFolders, let tree, !tree.isPartial, !showsPair else { return nil }
        // Kept for the map itself, which is never changed where it is (`draftTree`): coming back from Backup shows the same
        // map again, and the chains made from it still hold.
        if let made = mapWork.madeChains, made.chains.tree === tree, made.edits == mapEdits { return made.chains }
        let chains = FolderChains(tree)
        mapWork.madeChains = (chains, mapEdits)
        return chains
    }

    /// The folder the ring draws for this one: the first of the chain it's collapsed into, or itself.
    func drawnFolder(_ node: UInt32) -> UInt32 { shownChains()?.drawn(node) ?? node }
}
