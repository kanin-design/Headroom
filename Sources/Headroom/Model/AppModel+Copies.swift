import Foundation

extension AppModel {
    /// Copies' answer for the tree on screen. Hard links and clones are already in the map, and aliases are read from the few
    /// folders that hold one, so those show at once. Duplicates are looked for only now, never at launch: groups remembered from
    /// an earlier search come back unread, and the rest are read biggest first, showing as they're found.
    func refreshCopies() {
        // In Backup the third view is Backed Up, and nothing is read for duplicates.
        guard view == .copies, mode == .freeUp, let tree, !tree.isPartial else { return }
        if let copies, copies.scanID == tree.scanID, copies.duplicatesDone { return }
        // Already looking, in this scan's numbering.
        if copiesReading, copiesScanID == tree.scanID { return }
        copiesStop?.value = true
        let stop = LockedFlag()
        copiesStop = stop
        copiesScanID = tree.scanID
        copiesReading = true
        copiesBytesRead = 0
        copiesGroupsDone = 0
        copiesGroupsTotal = 0
        let rules = self.rules
        let memory = duplicateMemory
        let kept = keptCopies
        let colours = copyColours
        let started = Date()
        let scanID = tree.scanID
        Task { [weak self] in
            let prepared = await Task.detached(priority: .userInitiated) { () -> (DuplicateSearch, CopiesMap)? in
                let aliases = Aliases.find(in: tree, rules: rules, stop: stop)
                guard !stop.value, let search = DuplicateSearch(tree: tree, rules: rules, memory: memory, aliases: aliases, stop: stop)
                else { return nil }
                let map = CopiesMap.build(
                    tree: tree, duplicates: search.known, aliases: aliases, duplicatesDone: search.unread.isEmpty, kept: kept, colours: colours)
                return (search, map)
            }.value
            guard let self else { return }
            guard let (search, firstMap) = prepared, !stop.value, self.workTree?.scanID == scanID else { self.copiesEnded(stop); return }
            self.copiesFound = search.known
            self.copiesAliasesFound = search.aliases
            self.copiesRemembered = search.remembered
            self.copiesGroupsTotal = search.unread.count
            self.showCopies(firstMap)
            if kept != self.keptCopies { self.rebuildCopies() }

            // A fully remembered search is complete. No timer, reader or second copy of the same map.
            if !search.unread.isEmpty {
                var shown = 0
                for await update in search.read(threads: Self.copyThreadCount, memory: memory, stop: stop) {
                    guard !stop.value, self.workTree?.scanID == scanID else { self.copiesEnded(stop); return }
                    self.copiesBytesRead = update.bytes
                    self.copiesGroupsDone = update.groups
                    guard update.done || update.sets.count != shown else { continue }
                    shown = update.sets.count
                    let kept = self.keptCopies, colours = self.copyColours
                    let found = search.known + update.sets
                    let map = await Task.detached(priority: .userInitiated) {
                        CopiesMap.build(
                            tree: tree, duplicates: found, aliases: search.aliases, duplicatesDone: update.done, kept: kept, colours: colours)
                    }.value
                    guard !stop.value, self.workTree?.scanID == scanID else { self.copiesEnded(stop); return }
                    self.copiesFound = found
                    self.showCopies(map)
                    if kept != self.keptCopies { self.rebuildCopies() }
                }
            }
            guard !stop.value, self.workTree?.scanID == scanID else { self.copiesEnded(stop); return }
            self.copiesSeconds = Date().timeIntervalSince(started)
            memory.save(keeping: search.paths)
            self.copiesEnded(stop)
        }
    }

    /// Only the search that's still the current one says reading has stopped. One stopped because the map changed under it
    /// makes way for a search of the new map.
    private func copiesEnded(_ stop: LockedFlag) {
        guard copiesStop === stop else { return }
        copiesStop = nil
        copiesReading = false
        if view == .copies, let tree, copies?.scanID != tree.scanID || copies?.duplicatesDone == false { refreshCopies() }
    }

    /// A few threads: the disk is the limit, and more only fight over it.
    nonisolated static var copyThreadCount: Int { min(4, max(2, ProcessInfo.processInfo.activeProcessorCount / 2)) }

    func stopCopies() {
        copiesRevision &+= 1
        copiesStop?.value = true
        copiesStop = nil
        copiesReading = false
    }

    /// The groups, open rows and in-flight work all refer to node numbers from the previous map.
    func clearCopies() {
        stopCopies()
        copies = nil
        copiesScanID = nil
        copiesFound = []
        copiesAliasesFound = []
        copyGroupsHere = []
        copiesOpen = []
        pointedCopyGroup = nil
        hotCopyGroup = nil
        pointedCopy = 0
    }

    private func showCopies(_ map: CopiesMap) {
        copiesRevision &+= 1
        copies = map
        copyColours.merge(map.colourOf) { _, new in new }
        refreshCopyGroups()
        if view == .copies, mode == .freeUp { relayout(.recolor) }
    }

    /// The groups that touch the folder in view: the list, like every list in the inspector, follows the zoom.
    func refreshCopyGroups() {
        guard let tree, let copies, copies.scanID == tree.scanID else {
            copyGroupsHere = []
            return
        }
        copyGroupsHere = copies.groups(under: focus, in: tree)
    }

    /// The sets the list shows, the biggest first: past the first sixty, it says how many more there are.
    var copySetsListed: [CopyGroup] { Array(copyGroupsHere.lazy.filter { $0.kind == .duplicate }.prefix(60)) }

    /// The sets worked out again from what the last search found, with nothing read: after something went to the Trash or came
    /// back, or you picked a different copy to stay.
    func rebuildCopies() {
        guard let tree = workTree, let copies, copies.scanID == tree.scanID else { return }
        copiesRevision &+= 1
        let revision = copiesRevision
        let found = copiesFound, aliases = copiesAliasesFound, kept = keptCopies, done = copies.duplicatesDone, colours = copyColours
        Task { [weak self] in
            let map = await Task.detached(priority: .userInitiated) {
                CopiesMap.build(tree: tree, duplicates: found, aliases: aliases, duplicatesDone: done, kept: kept, colours: colours)
            }.value
            guard let self, self.workTree === tree, self.copiesRevision == revision else { return }
            self.showCopies(map)
        }
    }

    /// Lights where these copies are on the ring: each one's own piece, or when it's too small to draw, the piece that holds
    /// it, lit as fully as the copy itself would be, so every place shows. A folder lights with what's in it, and the folders
    /// on the way out light a little, as anything's do. `primary` stands out from the rest.
    private func lightCopies(_ nodes: [UInt32], primary: UInt32? = nil, of group: CopyGroup) {
        chart.highlight(nodes.filter { $0 != 0 }, primary: primary, tint: group.colour.linearP3, gathered: .shown)
    }

    /// How many of a set's copies are outside the folder in view, where the ring can't show them.
    func copiesOutside(_ group: CopyGroup) -> Int {
        guard let tree, focus != 0 else { return 0 }
        return group.nodes.filter { $0 != 0 && !tree.isInside($0, focus) }.count
    }

    /// The set of copies a piece on the ring holds, in Copies while freeing up: its row in the inspector lights with it.
    func copySet(at p: Piece) -> CopyGroup? {
        guard view == .copies, mode == .freeUp, let tree, let copies, copies.scanID == tree.scanID, !p.isSmaller, !p.role.isSpace else { return nil }
        return copies.set(of: p.node)
    }

    /// Points at a row in the inspector: every copy lights up on the ring in the set's colour, and so does the way out to each
    /// one, however small it is there, and the names around the ring say where each one is.
    func pointAtCopyGroup(_ group: CopyGroup?) {
        guard pointedCopyGroup != group?.id || pointedCopy != 0 || group == nil else { return }
        pointedCopy = 0
        guard let group else {
            hotCopyGroup = nil
            pointedCopyGroup = nil
            highlight(nodes: [])
            chart.relabel(after: 0.05)
            return
        }
        lightCopies(group.nodes, of: group)
        hotCopyGroup = group.id
        pointedCopyGroup = group.id
        chart.relabel(after: 0.05)
    }

    /// The same with nothing to put out: the ring has let go of the set's light already.
    func forgetPointedCopies() {
        pointedCopy = 0
        pointedCopyGroup = nil
        hotCopyGroup = nil
        chart.relabel(after: 0.05)
    }

    /// The pointer left a set's row: unless another set, or one copy, is pointed at by now. Going straight from one row to
    /// the next, the next one's arrival can come first.
    func stopPointing(atCopyGroup group: CopyGroup) {
        guard pointedCopyGroup == group.id, pointedCopy == 0 else { return }
        pointAtCopyGroup(nil)
    }

    /// The pointer left one copy in an open set: the whole set lights again while the pointer is still on the set's row, and
    /// nothing does once it's off it, unless another copy or another set is pointed at by now.
    func stopPointing(atCopy node: UInt32, of group: CopyGroup, stillOnSet: Bool) {
        guard pointedCopy == node, pointedCopyGroup == group.id else { return }
        pointAtCopyGroup(stillOnSet ? group : nil)
    }

    /// Points at one copy in an open set: it stands out, and the other copies of the same file light with it, so you can see
    /// which is which and where the others are.
    func pointAtCopy(_ node: UInt32, of group: CopyGroup) {
        let isFolder = tree?.nodes[Int(node)].has(NodeFlag.directory) == true
        let set = isFolder ? nil : group.sets.first { $0.keeper == node || $0.extras.contains(node) }
        let others = set.map { [$0.keeper] + $0.extras } ?? [node]
        // A folder lights all of what's in it; a file stands out from the copies lit with it.
        lightCopies(others, primary: isFolder ? nil : node, of: group)
        pointedCopy = node
        hotCopyGroup = group.id
        if pointedCopyGroup != group.id {
            pointedCopyGroup = group.id
            chart.relabel(after: 0.05)
        }
    }

    /// You picked the copy that stays, or for a row of many files, the folder that keeps them: it does from now on, whatever
    /// the rules would pick.
    func keepCopy(_ node: UInt32, of group: CopyGroup) {
        guard let tree, let path = tree.path(node) else { return }
        // A folder decides for the whole row. A file only for its own set: the other sets in the row keep their own choice.
        var undecided = group.nodes + group.homes + [group.home] + group.others
        if !tree.nodes[Int(node)].has(NodeFlag.directory), let set = group.sets.first(where: { $0.keeper == node || $0.extras.contains(node) }) {
            undecided = [set.keeper] + Array(set.extras)
        }
        for other in undecided where other != 0 {
            if let p = tree.path(other) { keptCopies.remove(p) }
        }
        keptCopies.insert(path)
        if !HiddenNames.isOn {
            Self.keptStore.save(keptCopies.sorted()) { [weak self] _ in
                self?.showTip(UIText.Messages.couldntSaveKeptCopies, for: 8)
            }
        }
        rebuildCopies()
    }

    /// Explicit keeper choices survive a lost duplicate cache. Keep the original array on disk.
    private static let keptStore = SavedJSON<[String]>(AppData.folder.appendingPathComponent("copies-kept.json"))

    static func loadKeptCopies() -> Set<String> {
        HiddenNames.isOn ? [] : Set(keptStore.load() ?? [])
    }

    // MARK: Taking the extra copies

    /// The copies a duplicates row would send to the Trash: all but the one that stays.
    func extraPaths(of group: CopyGroup) -> [(node: UInt32, path: String)] {
        guard let tree else { return [] }
        return group.extras.compactMap { node in planPath(node, in: tree).map { (node, $0) } }
    }

    func duplicateTick(_ group: CopyGroup) -> TickState {
        guard let tree else { return .none }
        func canGo(_ node: UInt32) -> Bool { tree.path(node).map { Safety.canTrash(PathMath.visible($0)) } ?? false }
        return CopyGroup.tick(of: group.extras, isPlanned: { isPlanned($0) }, canGo: canGo)
    }

    /// Ticks or unticks a duplicates row: its extra copies go into the plan as things picked by hand, each saying which copy
    /// stays. The one button does the rest, as for anything else, so they go to the Trash, and Undo brings them back.
    func toggleDuplicate(_ group: CopyGroup) {
        guard let tree, mayEditPlan(), group.kind == .duplicate else { return }
        let extras = extraPaths(of: group)
        if duplicateTick(group) == .all {
            plan.takeBack(contentsOf: extras.map(\.path))
            planChanged()
            return
        }
        let able = extras.filter { Safety.canTrash($0.path) }
        guard !able.isEmpty else {
            showTip(UIText.Messages.theseFilesAreProtected)
            return
        }
        var keepers: [UInt32: UInt32] = [:]
        for set in group.sets { for extra in set.extras { keepers[extra] = set.keeper } }
        // A row can be thousands of files in a few folders, and a folder's files are on its disk.
        var disks: [String: String?] = [:]
        var picked: [PlanItem] = []
        for e in able where !isPlanned(e.node) {
            // Without the copy you keep, by the path you see, there's nothing to read this one against when it goes.
            guard let keeper = keepers[e.node], let kept = tree.path(keeper).map(PathMath.visible) else { continue }
            let folder = (e.path as NSString).deletingLastPathComponent
            let disk = disks[folder] ?? Cleaner.diskID(of: folder)
            disks[folder] = disk
            planPlaces.remember(e.node, at: e.path)
            picked.append(
                PlanItem(
                    id: PlanItem.id(pickedByHand: e.path), title: tree.name(e.node), note: UIText.Shared.duplicateOf(tree.friendlyPath(keeper)),
                    tierRaw: Tier.yourCall.rawValue,
                    paths: [e.path], byHand: true, lastKnownBytes: tree.totals[Int(e.node)], diskID: disk, keptCopy: kept))
        }
        plan.add(contentsOf: picked)
        planChanged()
    }
}
