import AppKit

/// A row of what a search found: a piece of the map, or a small file, which isn't on it.
enum SearchRow: Hashable {
    case map(UInt32)
    case small(SmallFile)

    /// The piece on the ring it lights: its own, or a small file's folder.
    var onRing: UInt32 {
        switch self {
        case .map(let node): node
        case .small(let file): file.onScreen
        }
    }
}

/// Finding something and opening it: the rows the keys walk through, the lit row, Return, holding ⌘ for the card, a click
/// that shows a file found and keeps the list, and a double-click that opens it.
extension AppModel {
    /// The small files found, as listed: the biggest, in the order chosen. The catalogue has no dates, so by date it's the
    /// biggest put newest first, with the dates read for them (`SmallFile.modified`).
    var listedSmallFiles: [SmallFile] {
        guard searchesSmallFiles, smallFilesGap == nil, let found = smallFound else { return [] }
        switch sortBy {
        case .size: return found.top
        case .name:
            return found.top.sorted {
                let order = NameOrder.compare($0.name, $1.name)
                return order != 0 ? order < 0 : $0.folderPath < $1.folderPath
            }
        case .date:
            return found.top.sorted {
                $0.modified != $1.modified ? $0.modified > $1.modified : NameOrder.compare($0.name, $1.name) < 0
            }
        }
    }

    /// Every row listed, in the order shown: the map's, then the small files'.
    var searchRows: [SearchRow] { searchListed.map(SearchRow.map) + listedSmallFiles.map(SearchRow.small) }

    /// The lit row after the finds changed. Typing lights the first row again, as Spotlight lights its top hit. Anything
    /// else (a zoom, a refresh, another order) keeps the same row lit while it's still listed.
    func placeCursor(fresh: Bool) {
        let rows = searchRows
        if !fresh, let searchCursor, rows.contains(searchCursor) { return }
        if searchCursor != rows.first { searchCursor = rows.first }
    }

    /// Whether you're typing in the search field.
    var typingInSearch: Bool { (mapView?.window?.firstResponder as? NSTextView)?.delegate is NSSearchField }

    /// What ⌘Y, ⌘O and the other menu keys act on while you type in the search field: the lit row, not what the pointer
    /// happens to rest on, unless it has moved onto another row of the list since the keys last moved the lit row.
    var keyedFind: NamedThing? {
        guard isSearching, typingInSearch, case .map(let node) = searchCursor, tree?.path(node) != nil else { return nil }
        if pointerOnFind != nil, !pointerIsStill { return nil }
        return NamedThing(node)
    }

    /// Whether the pointer is where it was when an arrow last moved the lit row.
    var pointerIsStill: Bool { cursorPointer.map { $0 == NSEvent.mouseLocation } ?? false }

    /// ↓ and ↑: the next or the last row lit, and lit on the ring. With ⌘ held, the card shows it.
    func moveCursor(by step: Int, peek: Bool) {
        let rows = searchRows
        guard !rows.isEmpty else { return }
        let at = searchCursor.flatMap { rows.firstIndex(of: $0) }
        let next = at.map { max(0, min(rows.count - 1, $0 + step)) } ?? 0
        let row = rows[next]
        if searchCursor != row { searchCursor = row }
        cursorPointer = NSEvent.mouseLocation
        switch row {
        case .map(let node): light(pointingAt: node)
        case .small(let file): light(pointingAt: file.onScreen, for: file)
        }
        guard case .map(let node) = row else { return }
        if peek {
            self.peek(at: node)
        } else if look != nil {
            showInLook(node, steppingIn: false)
        }
    }

    /// Return, and a double-click: a file opens in its app, so a film plays. A folder goes in on the ring, as a click
    /// does, and the search with it. Something gone since the disk was read beeps.
    func openFind(_ row: SearchRow) {
        switch row {
        case .map(let node):
            guard let tree, Int(node) < tree.count else { return }
            let n = tree.nodes[Int(node)]
            if n.has(NodeFlag.directory), n.firstChild != 0 {
                openFromList(node)
                return
            }
            guard let path = realPath(of: node), FileManager.default.fileExists(atPath: path) else {
                NSSound.beep()
                return
            }
            open(NamedThing(node))
        case .small(let file):
            guard let path = file.path, FileManager.default.fileExists(atPath: path) else {
                NSSound.beep()
                return
            }
            open(file)
        }
    }

    /// A click on a row. A file is shown where it is: the ring goes to its folder, and the list stays as it was, so you
    /// can click through what was found. A folder goes in, and the search with it. The second click of a double-click
    /// opens the file the first chose; after a folder, it's the ring's rule: what's under the pointer now isn't what
    /// you meant (`noteClick`).
    func clickFind(_ row: SearchRow, clicks: Int? = nil) {
        if (clicks ?? NSApp.currentEvent?.clickCount ?? 1) >= 2 {
            guard clickedFind == row, !goesIn(row) else { return }
            clickedFind = nil
            openFind(row)
            return
        }
        clickedFind = row
        cursorPointer = nil
        if searchCursor != row { searchCursor = row }
        if goesIn(row) {
            openFind(row)
            return
        }
        let kept = searchScope
        showingFind = true
        openFromList(row.onRing)
        showingFind = false
        searchKeptTo = kept
    }

    /// Whether a row is a folder the ring goes into.
    private func goesIn(_ row: SearchRow) -> Bool {
        guard case .map(let node) = row, let tree, Int(node) < tree.count else { return false }
        let n = tree.nodes[Int(node)]
        return n.has(NodeFlag.directory) && n.firstChild != 0
    }

    // MARK: Holding ⌘

    /// The card on a row, while ⌘ is held: opened if it's closed, and closed again when ⌘ is let go. The keyboard stays in
    /// the search field, so typing and the arrows go on there.
    func peek(at node: UInt32) {
        if look == nil {
            openLook(node, keepingKeyboard: true)
            peeking = look != nil
        } else {
            showInLook(node, steppingIn: false)
        }
    }

    func endPeek() {
        guard peeking else { return }
        peeking = false
        closeLook()
    }

    /// The pointer moved on a row. From now on the keys act on what it's on, and with ⌘ held the card shows that row,
    /// which is lit, so Return after letting go opens what you just looked at. A row only scrolled under a still pointer
    /// doesn't count.
    func pointerMoved(onFind row: SearchRow, command: Bool = NSEvent.modifierFlags.contains(.command)) {
        if pointerIsStill { return }
        cursorPointer = nil
        guard command, isSearching else { return }
        if searchCursor != row { searchCursor = row }
        if case .map(let node) = row { peek(at: node) }
    }

    // MARK: The card beside the row

    /// The lit row, when the card shows it and the list is in sight: the card sits beside it.
    func findBesideLook() -> SearchRow? {
        guard isSearching, panelOpen, let look, let searchCursor, case .map(let node) = searchCursor, node == look.node else { return nil }
        return searchCursor
    }

    /// Where a row and the list's part in sight are on the screen, once the list has laid that row out. A row scrolled out
    /// of sight is taken at the list's edge.
    func screenPlace(of row: SearchRow) -> (row: NSRect, list: NSRect)? {
        guard let lit = litFindFrame, lit.row == row, let view = findsView, let window = view.window else { return nil }
        let list = window.convertToScreen(view.convert(view.bounds, to: nil))
        var frame = window.convertToScreen(view.convert(lit.frame, to: nil))
        frame.origin.y = max(list.minY, min(frame.minY, list.maxY - frame.height))
        return (frame, list)
    }

    /// The lit row was laid out somewhere new: it lit, or the list scrolled.
    func litFindMoved(_ row: SearchRow, to frame: CGRect) {
        litFindFrame = (row, frame)
        if look != nil { LookPanel.shared.follow(self) }
    }

    // MARK: Keys

    /// ↓ ↑, ⌘↓ ⌘↑ and Return in the search field, while finds are listed; letting go of ⌘ closes a card it opened.
    /// Everything else, and these while typing in a Japanese or Chinese input method, stays the text's.
    func watchSearchKeys() {
        guard searchKeyWatch == nil else { return }
        searchKeyWatch = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            return self.handleSearchKey(event) ? nil : event
        }
    }

    private func handleSearchKey(_ event: NSEvent) -> Bool {
        if event.type == .flagsChanged {
            if peeking, !event.modifierFlags.contains(.command) { endPeek() }
            return false
        }
        guard isSearching, panelOpen, let window = event.window, window === mapView?.window,
            let editor = window.firstResponder as? NSTextView, editor.delegate is NSSearchField, !editor.hasMarkedText()
        else { return false }
        let keys = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch event.keyCode {
        case 53:  // escape: the card first, then the field's own (it empties the field)
            guard keys.isEmpty, look != nil else { return false }
            closeLook()
            return true
        case 125, 126:  // down, up
            guard keys.isEmpty || keys == .command, !searchRows.isEmpty else { return false }
            moveCursor(by: event.keyCode == 125 ? 1 : -1, peek: keys == .command)
            return true
        case 36, 76:  // return, enter
            guard keys.isEmpty, let searchCursor else { return false }
            openFind(searchCursor)
            return true
        default:
            return false
        }
    }

    // MARK: Dragging out

    /// A row dragged onto a Finder folder on the same disk moved it there: the disk is read again when you come back, as
    /// after a clean.
    func findDraggedAway() {
        rescanWhenBack = true
    }

    /// Whether a row may be dragged away, or only copied: what Headroom wouldn't put in the Trash stays where it is.
    func mayMoveFind(_ row: SearchRow) -> Bool {
        switch row {
        case .map(let node): canSendToTrash(node)
        case .small(let file): file.path.map(Safety.canTrash) ?? false
        }
    }

    /// Where a row is on the disk, for dragging it out.
    func url(of row: SearchRow) -> URL? {
        switch row {
        case .map(let node): realPath(of: node).map { URL(fileURLWithPath: $0) }
        case .small(let file): file.path.map { URL(fileURLWithPath: $0) }
        }
    }
}
