import AppKit
import Observation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

extension AppModel {
    // MARK: Pointer

    /// What the ring lit as pointed at changed: under the pointer, from a name or a row, or the card's. The middle of the
    /// ring, the list and the inspector say what it is.
    func pointed(at pointed: SunburstPointed?) {
        mapWork.linksTask?.cancel()
        let layout = engine.layout
        guard let pointed, let tree, pointed.piece < layout.pieces.count else {
            if view == .copies { hotCopyGroup = nil }
            hover = nil
            hotBox = nil
            litRow.light(nil)
            mapWork.hoverLetGo?.cancel()
            mapWork.hoverLetGo = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(80))
                guard let self, !Task.isCancelled else { return }
                self.showHover(atOnce: true)
            }
            return
        }
        let index = pointed.piece
        let p = layout.pieces[index]
        // What's lit while the card is open is what the card is about, not what the pointer is on.
        if look == nil { pointerTookOver(onMap: true) }
        // The list says so too: one set of data, shown two ways.
        if mode == .freeUp, let at = reclaim?.rowIndex(of: p.node), let id = reclaim?.rowIDs[at] {
            litRow.light(id)
            hotBox = boxOfRow[id]
        } else {
            litRow.light(nil)
            hotBox = nil
        }
        // In Copies, the set under the pointer: its row in the inspector lights up too.
        if view == .copies { hotCopyGroup = copySet(at: p)?.id }
        var info = describe(p, index: index, tree: tree)
        hover = info
        showHover()
        // Whether its files also have another path, and when it was last used, are worked out off the main thread once
        // the pointer has rested there a moment, and the line shows them when they're ready. Pointing at something else
        // stops it, so a pointer on its way across the ring asks for nothing.
        let wantsLinks =
            !info.inTrash && !p.isSmaller && !p.role.isSpace && !tree.links.isEmpty && tree.nodes[Int(p.node)].flags & NodeFlag.synthetic == 0
        if hasFullAccess, wantsLinks || info.tellsUse {
            let node = p.node, bytes = p.size, tellsUse = info.tellsUse
            mapWork.linksTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled else { return }
                let work = Task.detached(priority: .userInitiated) {
                    LastUse.find(node, bytes: bytes, links: wantsLinks, use: tellsUse, in: tree)
                }
                let found = await withTaskCancellationHandler {
                    await work.value
                } onCancel: {
                    work.cancel()
                }
                guard let self, found.links != nil || found.use != nil, !Task.isCancelled, self.tree === tree, self.hover?.pieceIndex == index else {
                    return
                }
                info.links = found.links
                if let use = found.use { info.note = use }
                self.hover = info
                self.showHover()
            }
        }
    }

    /// The middle says what's under the pointer. A pointer on its way across the ring is on something new far more often
    /// than anyone can read, and every change of the text costs the window a pass of layout and drawing (about 3 ms,
    /// measured), which is what made the ring's light stutter behind the pointer. So the text changes at most twenty times a
    /// second: at once when it hasn't just changed, and otherwise as soon as it may, to whatever is under the pointer by
    /// then. The ring's own light never waits.
    func showHover(atOnce: Bool = false) {
        mapWork.hoverLetGo?.cancel()
        mapWork.hoverLetGo = nil
        guard hoverShown != hover else { return }
        let wait = mapWork.hoverShownAt + 0.05 - CACurrentMediaTime()
        if atOnce || wait <= 0 {
            mapWork.hoverPending?.cancel()
            mapWork.hoverPending = nil
            hoverShown = hover
            mapWork.hoverShownAt = CACurrentMediaTime()
        } else if mapWork.hoverPending == nil {
            mapWork.hoverPending = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                guard let self, !Task.isCancelled else { return }
                self.mapWork.hoverPending = nil
                // Off the ring by now: letting go has its own, later moment.
                if self.hover != nil { self.showHover(atOnce: true) }
            }
        }
    }

    /// How a thing under the pointer lights the ring, beyond itself and what's inside it: nothing elsewhere. On both disks,
    /// in Map, what in it is backed up takes the colour Backed Up gives it; Backed Up, and Copies, colour what they're about
    /// already.
    func lighting(pointingAt node: UInt32) -> SunburstLighting? {
        guard view == .map, let tree, let pair, pair.tree === tree else { return nil }
        let backedUp = pair.backedUp
        return SunburstLighting(tint: PairPlace.both.colour, tints: { backedUp.contains($0) })
    }

    /// A click on the ring or a name, as Headroom means it. The middle goes back out, or with the card open, shows the folder
    /// you're in; a click away from the ring lets go of what's selected, or closes the card.
    func handle(_ click: SunburstClick) -> Bool {
        switch click.target {
        case .centre:
            if look != nil { showInLook(focus, steppingIn: false) } else { goUp() }
        case .nothing:
            if look != nil { closeLook() } else { selected = nil }
        case .piece(let p):
            self.click(piece: p.piece, count: click.count)
        case .label(let p):
            openLabel(piece: p.piece, count: click.count)
        }
        return true
    }

    /// The map's keys, which are the list's too: ↓ and ↑ step through whichever list is on screen.
    func mapKey(_ event: NSEvent) -> Bool {
        if handleListKey(event) { return true }
        // Escape and Delete are the chart's: they go back, through `onBack`.
        switch event.keyCode {
        case 49:  // space selects; with shift, the card
            if event.modifierFlags.contains(.shift) { toggleLook() } else { spaceSelect() }
        default: return false
        }
        return true
    }

    func describe(_ p: Piece, index: Int, tree: DiskTree) -> HoverInfo {
        var info = describeLines(p, index: index, tree: tree)
        info.icon = p.isSmaller ? .symbol("ellipsis") : centreIcon(p.node)
        info.titles = chart.nameForms(ofPiece: index, full: info.title)
        return info
    }

    private func describeLines(_ p: Piece, index: Int, tree: DiskTree) -> HoverInfo {
        // Both sides: where it is. Which half it's in says which side you're pointing at.
        if let pair, pair.tree === tree, !p.isSmaller, var place = pair.places[p.node] {
            // A folder cut into stretches: this stretch's place is that of what it's over.
            let pieces = engine.layout.pieces
            if p.isStretch, index + 1 < pieces.count, pieces[index + 1].parent == Int32(index), let first = pair.places[pieces[index + 1].node] {
                place = first
            }
            return HoverInfo(
                pieceIndex: index, node: p.node, title: displayName(piece: p), bytes: p.size, share: "",
                note: place.title(drive: pair.driveName, source: pair.source))
        }
        // A moved file, drawn from its note: where it is now.
        if !p.isSmaller, let ghost = tree.ghosts[p.node], tree.isGhost(p.node) {
            let connected = drive(of: ghost) != nil
            return HoverInfo(
                pieceIndex: index, node: p.node, title: ghost.name, bytes: ghost.size,
                share: UIText.Middle.onDriveNow(ghost.driveName, connected: connected),
                note: UIText.Middle.movedAgo(LastUse.ago(ghost.moved, now: Date())))
        }
        // In Copies the line under the size says what it is there: an extra copy, the copy that stays, how much is extra.
        if view == .copies, mode == .freeUp, !p.isSmaller, let copies, copies.scanID == tree.scanID,
            let text = copies.note(for: p.node, total: p.size, in: tree)
        {
            return HoverInfo(pieceIndex: index, node: p.node, title: displayName(piece: p), bytes: p.size, share: "", note: text)
        }
        let n = tree.nodes[Int(p.node)]
        let base = tree.totals[Int(focus)]
        let percent = base > 0 ? Double(p.size) / Double(base) * 100 : 0
        let percentText = SunburstFormat.decimal(percent, places: percent >= 10 ? 0 : 1) + "%"
        var share = focus == 0 ? UIText.Middle.shareOfDisk(percentText) : UIText.Middle.shareOf(percentText, ringName(focus))
        if tree.isPartial, !p.isSmaller {
            if p.node == tree.hidden { share = UIText.Middle.notScannedYet } else if tree.isStillGrowing(p.node) { share = UIText.Middle.soFar }
        }
        var note = ""
        var tellsUse = false
        var shrank = false
        let ownShape = p.node == tree.free || p.node == tree.hidden
        if view == .changes, let changes, changes.isUntouched {
            // All of it, or how much of it. A piece that's been touched says when, as it would on the map.
            let untouched = changes.value(of: p.node)
            if untouched > 0 {
                // The window is in the panel, so a part only needs saying how much: the whole line has to fit in the middle.
                note =
                    Double(untouched) >= Double(p.size) * 0.999
                    ? UIText.Middle.untouchedFor(changeWindow.span) : UIText.Middle.untouchedSize(formatBytes(UInt64(untouched)))
            } else if !ownShape, !p.isSmaller, p.role != .unreadable, !(tree.isPartial && tree.isStillGrowing(p.node)) {
                share = ""
                tellsUse = !(n.has(NodeFlag.synthetic) || (n.rule != 0 && rules.rule(n.rule).tier == .handsOff))
            }
        } else if view == .changes, let changes {
            let delta = changes.value(of: p.node)
            if delta > 0 {
                note = UIText.Middle.grewBy(formatBytes(UInt64(delta)), changes.shortCaption)
            } else if delta < 0 {
                note = UIText.Middle.shrankBy(formatBytes(UInt64(-delta)), changes.shortCaption)
                shrank = true
            }
        } else if !ownShape, !p.isSmaller, p.role != .unreadable, !(tree.isPartial && tree.isStillGrowing(p.node)) {
            // The ring already shows its share. Once the pointer rests, the line says when it was last used, except on
            // macOS's own parts, which have nothing to add.
            share = ""
            if let path = tree.path(p.node), LastUse.isInTrash(PathMath.visible(path), home: NSHomeDirectory()) {
                return HoverInfo(
                    pieceIndex: index, node: p.node, title: displayName(piece: p), bytes: p.size,
                    share: "", note: LastUse.trashLine, inTrash: true)
            }
            let leftAlone = n.has(NodeFlag.synthetic) || (n.rule != 0 && rules.rule(n.rule).tier == .handsOff)
            tellsUse = !leftAlone
        }
        return HoverInfo(
            pieceIndex: index, node: p.node, title: displayName(piece: p), bytes: p.size,
            share: share, note: note, tellsUse: tellsUse, shrank: shrank)
    }

    /// Lights up one thing from the panel or a label, as if the pointer were on it.
    func highlight(node: UInt32?) {
        chart.point(at: node)
    }

    /// Lights up many things at once: every node_modules on the disk. Whatever is too small to draw lights what holds it.
    func highlight(nodes: [UInt32]) {
        chart.highlight(nodes, gathered: .held)
    }

    /// Works out what this click means for a double-click. The first click on a folder has already gone in, so what's under the
    /// pointer at the second isn't what you meant: `ignore`. The second click on the same file opens it, as in the Finder.
    private func noteClick(on p: Piece, in tree: DiskTree, count: Int) -> (ignore: Bool, opensFile: Bool) {
        if count >= 2, Date().timeIntervalSince(mapWork.zoomedAt) < NSEvent.doubleClickInterval { return (true, false) }
        let n = tree.nodes[Int(p.node)]
        let isFile = !p.isSmaller && !n.has(NodeFlag.free) && (!n.has(NodeFlag.directory) || n.firstChild == 0) && tree.path(p.node) != nil
        let opens = count == 2 && isFile && mapWork.clickedFile == p.node
        mapWork.clickedFile = isFile ? p.node : nil
        return (false, opens)
    }

    /// A click on the ring opens what's there, whatever the mode: a folder zooms in, a file is shown in the inspector and a
    /// double-click opens it. Selecting for Free Up or Backup is Space, the list's ticks or the card, never a click, so
    /// the ring can always be browsed.
    func click(piece index: Int, count: Int = 1) {
        guard let tree, index < engine.layout.pieces.count else { return }
        let p = engine.layout.pieces[index]
        let n = tree.nodes[Int(p.node)]
        let meaning = noteClick(on: p, in: tree, count: count)
        guard !meaning.ignore else { return }
        // With the card open, a click shows that piece in the card, and a double-click goes there.
        if look != nil {
            guard !p.isSmaller, tree.path(p.node) != nil else {
                closeLook()
                return
            }
            if count < 2 {
                showInLook(p.node, steppingIn: false)
                return
            }
            closeLook()
            if n.has(NodeFlag.directory), n.firstChild != 0 {
                zoom(into: p.node, from: p)
            } else {
                selected = p.node
                showPanel(true)
                if meaning.opensFile { open(NamedThing(p.node)) }
            }
            return
        }
        open(piece: index)
        // A moved file is only a note here now: there's nothing to open.
        if meaning.opensFile, !tree.isGhost(p.node) { open(NamedThing(p.node)) }
    }

    /// A name around the ring opens what it names, in every view. Selecting is for the ring itself, so that reading a name
    /// can't select anything for the Trash.
    private func openLabel(piece index: Int, count: Int = 1) {
        guard let tree, index < engine.layout.pieces.count else { return }
        let p = engine.layout.pieces[index]
        let meaning = noteClick(on: p, in: tree, count: count)
        guard !meaning.ignore else { return }
        closeLook()
        chart.point(at: nil)
        open(piece: index)
        if meaning.opensFile { open(NamedThing(p.node)) }
    }

    func open(piece index: Int) {
        guard let tree, index < engine.layout.pieces.count else { return }
        let p = engine.layout.pieces[index]
        let n = tree.nodes[Int(p.node)]
        // Free space opens nothing, and doesn't change the mode.
        if n.has(NodeFlag.free) { return }
        if p.isSmaller {
            if p.node != focus { zoom(into: p.node) }
            return
        }
        if !n.has(NodeFlag.directory) || n.firstChild == 0 {
            selected = p.node
            showPanel(true)
            return
        }
        if let pair, pair.tree === tree, focus == 0 {
            // A half is that side alone: the Mac's map, or the drive's backup folder. The middle goes back to both.
            if p.node == pair.macSide || p.node == pair.driveSide {
                if tree.totals[Int(p.node)] == 0 {
                    showTip(
                        p.node == pair.driveSide ? UIText.Messages.nothingHereOn(pair.driveName) : UIText.Messages.nothingHereOn(pair.source.inText))
                } else {
                    zoom(into: p.node, from: p)
                }
                return
            }
            // A folder opens as both disks again: that folder on the Mac beside its backup. A folder only on the drive opens on
            // its half.
            if let mine = pair.isOnDrive(p.node) ? pair.counterpart(p.node) : p.node, let real = pair.realOf[mine] {
                showBothDisks(of: real)
                return
            }
        }
        zoom(into: p.node, from: p)
    }

    /// Both disks again, for this folder in the map.
    func showBothDisks(of real: UInt32) {
        guard let pair, pair.tree === tree, real != focusBeforePair else { return }
        focusBeforePair = real
        applyGhosts()
    }

    func zoom(into node: UInt32, from piece: Piece? = nil) {
        // A folder collapsed into another opens as the piece it's drawn in.
        let node = drawnFolder(node)
        guard node != focus else { return }
        let source = piece ?? engine.layout.piece(of: node).map { engine.layout.pieces[$0] }
        trail.append(focus)
        focus = node
        selected = nil
        mapWork.zoomedAt = Date()
        refreshRing(.settle, move: .into(source))
        if view == .copies { refreshCopyGroups() }
        refreshStory()
        readFocusFirst()
    }

    func goUp() {
        if selected != nil {
            selected = nil
            return
        }
        // At the top of both disks, up is the folder the Mac's half is in, as both disks again.
        if let pair, pair.tree === tree, focus == 0, let real = bareTree, let here = focusBeforePair, here != 0 {
            showBothDisks(of: real.nodes[Int(here)].parent)
            return
        }
        guard let tree, focus != 0 else { return }
        if let back = trail.popLast() {
            go(to: back, keepingTrail: true)
            return
        }
        go(to: tree.nodes[Int(focus)].parent, keepingTrail: true)
    }

    /// The folder this one is in, as the Finder's Enclosing Folder goes, however you got here. Esc instead goes back out the
    /// way you came in. Like Esc, it lets go of what's selected first.
    func goToEnclosingFolder() {
        if selected != nil {
            selected = nil
            return
        }
        guard let tree, focus != 0 else { return }
        let up = drawnFolder(tree.nodes[Int(focus)].parent)
        if trail.last == up { trail.removeLast() }
        go(to: up, keepingTrail: true)
    }

    func go(to node: UInt32, keepingTrail: Bool = false) {
        let node = drawnFolder(node)
        guard node != focus else { return }
        if !keepingTrail { trail = [] }
        let old = focus
        focus = node
        selected = nil
        mapWork.zoomedAt = Date()
        // The piece that holds where you were tells the zoom which way to go.
        refreshRing(.settle, move: .outFrom(old))
        if view == .copies { refreshCopyGroups() }
        refreshStory()
        readFocusFirst()
    }

    /// A view or a mode, whichever it is.
    func setLens(_ new: Lens) {
        if new.isAction { setMode(new) } else { setView(new) }
    }

    /// How the ring is drawn. The panel, and what's selected, stay as they are.
    func setView(_ new: Lens) {
        guard !new.isAction, new != view else { return }
        closeLook()
        dropCursor()
        view = new
        // A search for duplicates carries on in another view, so coming back to Copies doesn't start it again.
        rememberWindow()
        hotCopyGroup = nil
        chart.calm = calmForView
        chart.glow = glowForView
        // Moved files and both sides are drawn on the Map only. A new picture drawn for them already has this view's colours.
        let redrawn = (showGhosts || showDriveSide || bareTree != nil) && applyGhosts()
        if !redrawn { relayout(.recolor) }
        if new == .copies { refreshCopies() }
        // Changes and Copies want the whole picture, so now you're waiting on the scan.
        if tree?.isPartial == true, !scanIsHurrying { scanState.activeScan?.scanner.setHurry(new != .map) }
    }

    /// How far the ring steps back in each view. Backed Up, Copies' place in Backup, is as bright as the map.
    var calmForView: Float { view == .map || (view == .copies && mode == .backup) ? 1 : (view == .copies ? 0.55 : 0) }

    /// How much the ring glows: less in Changes, where colour says what changed.
    var glowForView: Float { view == .changes ? 0.35 : 1 }

    /// What you're doing. Each mode keeps its own selection.
    func setMode(_ new: Lens) {
        guard new.isAction, new != mode else { return }
        closeLook()
        dropCursor()
        mode = new
        rememberWindow()
        selected = nil
        showPanel(true)
        pointing = nil
        pointedThing = nil
        hotBox = nil
        litRow.light(nil)
        if new == .freeUp, !plan.isEmpty { runChecks() }
        chart.calm = calmForView
        if new == .backup {
            refreshDrivesSoon()
            dropGoneFromBackup()
        }
        // A new picture drawn for both disks, or for the map back in their place, already stripes this mode's selection.
        let redrawn = (showGhosts || showDriveSide || bareTree != nil) && applyGhosts()
        if !redrawn { relayout(.recolor) }
        // The two-disk picture has its own numbering. Start duplicate checks only on the restored map.
        if new == .freeUp, view == .copies { refreshCopies() }
    }
}
