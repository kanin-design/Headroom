import AppKit

/// The keyboard in the inspector's list, in whichever mode and view it is.
extension AppModel {
    /// The list's rows, from the top. None while the list isn't on screen: a key never acts on what you can't see.
    var listStops: [ListStop] {
        guard panelOpen, !isSearching else { return [] }
        let changed = view == .changes ? (changesListed(shrinking: false) + changesListed(shrinking: true)).map(ListStop.change) : []
        if mode == .backup { return changed + backupFilesListed.map(ListStop.file) }
        if view == .copies { return copySetsListed.map(ListStop.copies) }
        return changed + ListStop.all(in: boxes, open: openBoxes, listedInFull: boxesListedInFull)
    }

    /// Whether the key was the list's. ↓ and ↑ always are; the others only once a row has the cursor.
    func handleListKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return false }
        return handleListKey(code: event.keyCode)
    }

    func handleListKey(code: UInt16) -> Bool {
        switch code {
        case 125: return moveCursor(1)  // down
        case 126: return moveCursor(-1)  // up
        case 36:  // return
            // Never empties, and never starts a second clean on top of one that's waiting for you.
            guard mode == .freeUp, panelOpen, !isSearching, afterClean == nil, !plan.isEmpty else { return false }
            cleanNow()
            return true
        default:
            guard let stop = cursorStop else { return false }
            switch code {
            case 51: toggle(stop)  // delete
            case 49: return look(at: stop)  // space
            case 124: return setOpen(stop, true)  // right
            case 123: return setOpen(stop, false)  // left
            case 40: return keep(stop)  // K
            case 46: return move(stop)  // M
            default: return false
            }
            return true
        }
    }

    /// The same moves, for a script: `keys jjxk`.
    func handleScriptKey(_ character: Character) {
        let codes: [Character: UInt16] = ["j": 125, "k": 126, "x": 51, "o": 124, "c": 123]
        if let code = codes[character] { _ = handleListKey(code: code) }
    }

    // MARK: The cursor

    private var cursorStop: ListStop? {
        guard let cursorRow else { return nil }
        return listStops.first { $0.id == cursorRow }
    }

    private func moveCursor(_ by: Int) -> Bool {
        let stops = listStops
        guard !stops.isEmpty else { return false }
        let at = stops.firstIndex { $0.id == cursorRow }.map { min(max($0 + by, 0), stops.count - 1) } ?? (by > 0 ? 0 : stops.count - 1)
        putCursor(on: stops[at])
        return true
    }

    /// Off a row that's about to leave the list, to the one after it, or the one before the last.
    private func moveCursorOn(from stop: ListStop) {
        let stops = listStops
        guard let at = stops.firstIndex(where: { $0.id == stop.id }), stops.count > 1 else { return dropCursor() }
        putCursor(on: stops[at + 1 < stops.count ? at + 1 : at - 1])
    }

    /// The row lights, and what it stands for lights on the ring, as with the pointer on it.
    private func putCursor(on stop: ListStop) {
        cursorRow = stop.id
        cursorMouse = NSEvent.mouseLocation
        switch stop {
        case .box(let box): point(at: box)
        case .thing(let row, let box): point(at: box, row: row)
        case .copies(let set): pointAtCopyGroup(set)
        case .change(let row): light(pointingAt: row.node, for: stop.id)
        case .file: break
        }
    }

    /// The pointer is on something else now, so the keys are for that. Only if it was the pointer that moved: a row that
    /// scrolled in under one lying still changes nothing.
    func pointerTookOver(onMap: Bool, at mouse: CGPoint = NSEvent.mouseLocation) {
        guard cursorRow != nil, mouse != cursorMouse else { return }
        dropCursor(lettingLightGo: !onMap)
    }

    /// The cursor leaves the list, and its light the ring: after a click, or as another list comes on screen. The ring lets
    /// go of a list's light by itself when the pointer comes onto it.
    func dropCursor(lettingLightGo: Bool = true) {
        guard let id = cursorRow else { return }
        cursorRow = nil
        if pointedCopyGroup == id, pointedCopy == 0 {
            if lettingLightGo { pointAtCopyGroup(nil) } else { forgetPointedCopies() }
        }
        letGo(of: id)
        guard let pointed = pointing?.id, pointed == id || id.hasSuffix("/" + pointed) else { return }
        if lettingLightGo { point(at: nil) } else { forgetPointing() }
    }

    // MARK: What the keys do

    private func toggle(_ stop: ListStop) {
        switch stop {
        case .box(let box): toggle(box)
        case .thing(let row, _): toggle(row)
        case .copies(let set): toggleDuplicate(set)
        case .file(let node):
            guard !isCleaning, let path = workTree?.path(node) else { return }
            moveCursorOn(from: stop)
            selectForBackup([PathMath.visible(path)])
        case .change(let row): toggleSelection(of: NamedThing(row.node))
        }
    }

    private func look(at stop: ListStop) -> Bool {
        let node: UInt32? =
            switch stop {
            case .box(let box): box.rows.first?.nodes.first
            case .thing(let row, _): row.nodes.first
            case .copies(let set): set.sets.first?.keeper
            // With both sides on screen, the map's numbers mean other things there.
            case .file(let node): tree === workTree ? node : nil
            case .change(let row): row.node
            }
        guard let node, node != 0 else { return false }
        openLook(node)
        return true
    }

    /// Opens a row, or closes it: closing a thing that isn't open goes to the box it's in.
    private func setOpen(_ stop: ListStop, _ open: Bool) -> Bool {
        switch stop {
        case .box(let box):
            guard openBoxes.contains(box.id) != open else {
                guard !open, let parent = boxes.first(where: { $0.kids.contains { $0.id == box.id } }) else { return false }
                putCursor(on: .box(parent))
                return true
            }
            toggleOpen(box)
        case .thing(let row, let box):
            if (expandedRow == row.id) != open {
                guard row.hasContents else { return false }
                toggleExpanded(row)
                // The ring went to what's in it, or came back, which let go of the cursor. It's still on this row.
                if cursorRow == nil, let same = listStops.first(where: { $0.id == stop.id }) { putCursor(on: same) }
            } else if !open, !box.isOneThing {
                putCursor(on: .box(box))
            } else {
                return false
            }
        case .copies(let set):
            guard copiesOpen.contains(set.id) != open else { return false }
            toggleOpen(set)
        case .change(let row):
            guard open else { return false }
            openFromList(row.node)
        case .file: return false
        }
        return true
    }

    private func keep(_ stop: ListStop) -> Bool {
        if case .file(let node) = stop {
            guard let path = workTree?.path(node) else { return false }
            moveCursorOn(from: stop)
            keepOnMac(PathMath.visible(path), true)
            return true
        }
        guard let row = stop.row, row.isPlannable else { return false }
        moveCursorOn(from: stop)
        keep(row)
        return true
    }

    private func move(_ stop: ListStop) -> Bool {
        guard let row = stop.row, row.action == .trash, row.nodes.count == 1, let path = tree?.path(row.nodes[0]) else { return false }
        // Only to a disk that's there: which of those that aren't is a choice for the menu.
        guard let disk = otherDisks(for: path).first(where: \.isPluggedIn) else {
            showTip(UIText.Messages.noOtherDisk)
            return true
        }
        planMove(row, to: disk)
        return true
    }

    func toggleOpen(_ box: Box) {
        Motion.animate(.snappy(duration: 0.2)) {
            if openBoxes.contains(box.id) { openBoxes.remove(box.id) } else { openBoxes.insert(box.id) }
        }
    }

    func toggleOpen(_ set: CopyGroup) {
        Motion.animate(.snappy(duration: 0.22)) {
            if copiesOpen.contains(set.id) { copiesOpen.remove(set.id) } else { copiesOpen.insert(set.id) }
        }
    }
}
