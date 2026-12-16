import Foundation

/// One immutable answer for the inspector, keyboard navigation and the ring. Name/date ordering and row
/// construction happen once when the result arrives, instead of once per redraw or key event.
struct SearchPage {
    let results: [UInt32]
    let listed: [UInt32]
    let bytes: UInt64
    let small: SmallFileResults?
    let gap: SmallFilesGap?
    let sortedSmall: [SmallFile]
    let rows: [SearchRow]

    init(
        results: [UInt32] = [], listed: [UInt32] = [], bytes: UInt64 = 0, small: SmallFileResults? = nil,
        gap: SmallFilesGap? = .notRead, order: SortBy = .size
    ) {
        self.results = results
        self.listed = listed
        self.bytes = bytes
        self.small = small
        self.gap = gap
        sortedSmall = gap == nil ? Self.sorted(small?.top ?? [], by: order) : []
        rows = listed.map(SearchRow.map) + sortedSmall.map(SearchRow.small)
    }

    private static func sorted(_ files: [SmallFile], by order: SortBy) -> [SmallFile] {
        switch order {
        case .size: return files
        case .name:
            return files.sorted {
                let order = NameOrder.compare($0.name, $1.name)
                return order != 0 ? order < 0 : $0.folderPath < $1.folderPath
            }
        case .date:
            return files.sorted {
                $0.modified != $1.modified ? $0.modified > $1.modified : NameOrder.compare($0.name, $1.name) < 0
            }
        }
    }
}

extension AppModel {
    // MARK: Search

    /// What a search was for, on which map as it was then.
    struct SearchKey: Equatable {
        let query: SearchQuery
        let tree: ObjectIdentifier
        let version: Int
        let count: Int
        let folder: UInt32

        /// Whether what this found is all there is to look among for the next: the same map, unchanged, the same folder,
        /// and a search that narrows this one (`SearchQuery.narrows`).
        func narrows(_ next: SearchKey) -> Bool {
            tree == next.tree && version == next.version && count == next.count && folder == next.folder && next.query.narrows(from: query)
        }
    }

    /// An in-progress search can be stopped without discarding the last finished page while typing.
    struct SearchWork {
        var started: SearchKey?
        var shown: SearchKey?
        var stop: StopFlag?
    }

    func resetSearch() {
        searchWork.stop?.set()
        searchWork = SearchWork()
        searchPage = SearchPage()
        searchCursor = nil
        clickedFind = nil
        pointerOnFind = nil
        cursorPointer = nil
        litFindFrame = nil
    }

    /// The folder a search looks in: the one it keeps to while the ring shows a file it found, or the one in view.
    var searchScope: UInt32 {
        let scope = searchKeptTo ?? focus
        return Int(scope) < (tree?.count ?? 0) ? scope : 0
    }

    /// The map and the small files, at once and off the main thread, shown together when both are done. A search still
    /// going when there's a newer one is dropped, and until the newer one is done the last one's finds stay shown.
    /// `typed` when only the text may have changed: the same text again is left alone, and a search that narrows the last
    /// looks only among what it found. Anything else that changes what's found searches it all again. What's listed is the
    /// first in the order chosen, worked out here too: 100,000 finds by name take tens of milliseconds to put in order.
    func runSearch(typed: Bool = false) {
        guard let tree else { return }
        let text = searchText.trimmingCharacters(in: .whitespaces)
        let query = SearchQuery(text)
        // Only what's in the folder the search keeps to, which is the one in view unless a file it found is.
        let folder = searchScope
        let key = SearchKey(query: query, tree: ObjectIdentifier(tree), version: treeVersion, count: tree.count, folder: folder)
        if typed, key == searchWork.started { return }
        guard text.count >= 2, !query.isEmpty else {
            resetSearch()
            chart.clearHighlight()
            return
        }
        searchWork.stop?.set()
        searchWork.started = key
        let earlier = typed && searchWork.shown?.narrows(key) == true ? searchResults : nil
        let small = smallFilesPlan(on: tree)
        let earlierSmall = smallFound
        let order = sortBy
        let stop = StopFlag()
        searchWork.stop = stop
        Task.detached(priority: .userInitiated) {
            let began = DispatchTime.now()
            async let onMap =
                earlier.map { Search.narrow($0, to: query, in: tree, stop: stop) } ?? Search.run(query, in: tree, within: folder, stop: stop)
            let smallFiles: SmallFileResults?
            if case .search(let catalogue, let map, let place) = small {
                let found = catalogue.search(query, in: map, within: place, after: earlierSmall, dates: order == .date, stop: stop)
                guard let found else { return }
                smallFiles = found
            } else {
                smallFiles = nil
            }
            let smallDone = DispatchTime.now()
            let found = await onMap
            guard !stop.isSet else { return }
            let listed = Search.first(Search.listed, of: found, by: order, in: tree)
            guard !stop.isSet else { return }
            let bytes = Search.bytes(of: found, in: tree, stop: stop)
            let done = DispatchTime.now()
            await MainActor.run {
                guard !stop.isSet else { return }
                self.searchWork.stop = nil
                // Another map took its place meanwhile: that one is searched.
                guard self.tree === tree else {
                    if self.isSearching { self.runSearch() }
                    return
                }
                self.searchMilliseconds = Double(done.uptimeNanoseconds - began.uptimeNanoseconds) / 1e6
                self.smallSearchMilliseconds = Double(smallDone.uptimeNanoseconds - began.uptimeNanoseconds) / 1e6
                self.searchWork.shown = key
                let gap: SmallFilesGap?
                switch small {
                case .off: gap = .notRead
                case .gap(let missing): gap = missing
                case .search: gap = nil
                }
                self.searchPage = SearchPage(
                    results: found, listed: listed, bytes: bytes, small: smallFiles.map(self.placedOnScreen), gap: gap, order: order)
                self.highlight(nodes: Array(found.prefix(400)))
                self.placeCursor(fresh: typed)
            }
        }
    }

    /// The folder a search is narrowed to, by name: the one in view. On both disks, at their top, the folder they're of.
    /// Nil for the whole disk.
    var searchFolderName: String? {
        let scope = searchScope
        if let pair, pair.tree === tree, scope == 0 || scope == pair.macSide {
            return pair.realFolder == 0 ? nil : bareTree.map { $0.name(pair.realFolder) } ?? (pair.macPath as NSString).lastPathComponent
        }
        return scope == 0 ? nil : displayName(scope)
    }

    // MARK: Small files

    /// How a search finds small files: not at all, not here and why, or in this catalogue, of this map, in this folder.
    private enum SmallFilesPlan: Sendable {
        case off
        case gap(SmallFilesGap)
        case search(SmallFileCatalogue, DiskTree, UInt32)
    }

    private func smallFilesPlan(on tree: DiskTree) -> SmallFilesPlan {
        guard searchesSmallFiles else { return .off }
        guard let (map, folder) = smallFilesPlace(on: tree) else { return .gap(.onDrive) }
        guard let catalogue = catalogue(for: map) else { return .gap(.notRead) }
        return .search(catalogue, map, folder)
    }

    /// The map the small files were catalogued with, under the picture on screen, and the folder in view on it. Moved files
    /// drawn back in are added after the map's own nodes, so the numbers are the same. Both disks number the Mac's half anew,
    /// and the drive's half has no catalogue: nil there.
    private func smallFilesPlace(on tree: DiskTree) -> (DiskTree, UInt32)? {
        let folder = Int(searchScope) < tree.count ? searchScope : 0
        guard let map = bareTree, catalogue(for: tree) == nil else { return (tree, folder) }
        if let pair, pair.tree === tree {
            if folder != 0 && pair.isOnDrive(folder) { return nil }
            return (map, folder == 0 || folder == pair.macSide ? pair.realFolder : pair.realOf[folder] ?? pair.realFolder)
        }
        return tree.ghostBase == UInt32(map.count) && Int(folder) < map.count ? (map, folder) : (tree, folder)
    }

    /// With both disks drawn, each file's folder on the Mac's half, by its path, or the nearest folder drawn.
    private func placedOnScreen(_ found: SmallFileResults) -> SmallFileResults {
        guard let pair, pair.tree === tree else { return found }
        var placed = found
        for i in placed.top.indices {
            var path = placed.top[i].folderPath
            var node: UInt32?
            while node == nil, path.count > 1 {
                node = pair.macNode(for: path)
                path = (path as NSString).deletingLastPathComponent
            }
            placed.top[i].onScreen = node ?? pair.macSide
        }
        return placed
    }

    /// Edit › Search Small Files. Turned on, the disk is read again from the start, quietly, because the names are
    /// written down as it's read. Turned off, the catalogues go.
    func setSearchesSmallFiles(_ on: Bool) {
        guard on != searchesSmallFiles else { return }
        searchesSmallFiles = on
        searchWork.stop?.set()
        searchWork.stop = nil
        if on {
            if isScanning { restartScan() } else { scan(readAll: true) }
        } else {
            catalogues = []
            searchPage = SearchPage(results: searchResults, listed: searchListed, bytes: searchBytes)
            placeCursor(fresh: false)
            SmallFiles.removeAll()
        }
        if isSearching { runSearch() }
    }

    func catalogue(for tree: DiskTree) -> SmallFileCatalogue? { catalogues.first { $0.matches(tree) } }

    func loadCatalogue(for tree: DiskTree) {
        guard searchesSmallFiles, let catalogue = SmallFileCatalogue.load(volume: tree.volumeName, for: tree) else { return }
        keep(catalogue)
    }

    /// A new map's catalogue, kept with the one for the map on screen until the new map replaces it.
    func keep(_ catalogue: SmallFileCatalogue) {
        // Turned off while the scan was writing it.
        guard searchesSmallFiles else {
            SmallFiles.removeAll()
            return
        }
        catalogues = catalogues.filter { old in tree.map(old.matches) ?? false } + [catalogue]
    }
}
