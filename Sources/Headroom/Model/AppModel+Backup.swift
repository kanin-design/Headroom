import AppKit
import Foundation

/// Backup's candidates as last worked out, and what they were worked out for: the map, the folder and the age. The map
/// is never changed where it is (`AppModel.draftTree`), so the same map means the same files; it's held weakly, only to
/// tell whether it's still the one. Switching to Backup and back shows other pictures of the same map, and keeps these.
struct BackupCandidatesMemo {
    weak var map: DiskTree?
    var focus: UInt32
    var age: Int
    var rows: [UInt32]
}

/// Backup: big files moved, or copied, to another drive, with a note left where each moved one was. It has a list of its
/// own, apart from Free Up's: a file is on one of them at a time, and each list only ever does its own thing.
extension AppModel {
    // MARK: Remembering

    func loadBackup() {
        guard !HiddenNames.isOn else { return }
        backup = BackupStore.load()
        refreshDrives()
        loadMoved()
    }

    func saveBackup() {
        guard !HiddenNames.isOn else { return }
        BackupStore.save(backup)
    }

    // MARK: Drives

    func refreshDrives() {
        // At launch they were listed while the window was being made.
        var now = LaunchReads.takeConnectedDrives() ?? DriveInfo.connected()
        // A location chosen on a drive the Finder doesn't list, such as a server's share mounted out of sight, is connected too
        // while it's mounted.
        for place in backup.usedLocations where !now.contains(where: { $0.isSame(as: place.drive) }) {
            if let there = DriveInfo.mounted(at: place.drive.mountPath), there.isSame(as: place.drive) { now.append(there) }
        }
        if now != drives { drives = now }
        // A drive that's back, perhaps renamed or mounted somewhere else, is the same drive by its ID.
        if let wanted = backup.destination?.drive, let found = connected(wanted), found != wanted {
            backup.destination?.drive = found
            for at in backup.knownDrives.indices where backup.knownDrives[at].isSame(as: found) { backup.knownDrives[at] = found }
            if var places = backup.locations {
                for at in places.indices where places[at].drive.isSame(as: found) { places[at].drive = found }
                backup.locations = places
            }
        }
        readBackupFolderOnce()
    }

    /// The whole of this Mac's backup folder on the drive, read once each time it's plugged in, so its half can be drawn
    /// for any folder while it's unplugged. It's Backup's own folder, so it's quick.
    private func readBackupFolderOnce() {
        guard let destination = backup.destination, let drive = connected(destination.drive), !backupFoldersRead.contains(drive.id) else {
            // Unplugged: read again when it's back.
            if let destination = backup.destination, connected(destination.drive) == nil { backupFoldersRead.remove(destination.drive.id) }
            return
        }
        backupFoldersRead.insert(drive.id)
        let folder = Self.backupFolder(of: BackupDestination(drive: drive, folder: destination.folder))
        let id = drive.id, fromTop = BackupPaths.fromDriveTop(folder, mount: drive.mountPath)
        Task.detached(priority: .utility) {
            guard FileManager.default.fileExists(atPath: folder), let read = DriveListings.read(folder), read.isWhole else { return }
            DriveListings.record(id, folder: fromTop, files: read.files)
        }
    }

    /// A folder as Backup's cards name it: on this Mac as you'd say it, and in the backup folder on the drive as the Mac's
    /// folder it mirrors.
    func shownFolder(_ folder: String) -> String {
        guard let destination = backup.destination else { return DiskTree.friendly(folder) }
        let top = Self.backupFolder(of: destination)
        return folder.hasPrefix(top + "/") ? DiskTree.friendly(String(folder.dropFirst(top.count))) : DiskTree.friendly(folder)
    }

    /// This Mac's backup folder on a drive, without a slash at the end.
    private static func backupFolder(of destination: BackupDestination) -> String {
        let root = BackupPaths.onDrive("/", under: destination.root)
        return root.hasSuffix("/") ? String(root.dropLast()) : root
    }

    /// Whether a file on the Mac is on the drive too, by the picture of both disks.
    func isBackedUp(_ path: String) -> Bool {
        guard let pair, let node = pair.macNode(for: path) else { return false }
        return pair.places[node] == .both
    }

    /// The drive as it's connected now, if it is.
    func connected(_ drive: DriveInfo) -> DriveInfo? { drives.first { $0.isSame(as: drive) } }

    /// The drive the map is of.
    var sourceDrive: DriveInfo? { volume.flatMap { v in drives.first { $0.mountPath == v.mountPath } } }

    /// What's free on the disk the map is of, as the ring counts it: the disk's own count of free blocks when it was read,
    /// which the Free piece is drawn from. The title, the middle of the ring, the disk's capsule and the cards all say this,
    /// so the disk has one number for its free space. (The system's figure for a drive, in `DriveInfo.free`, also counts
    /// purgeable space macOS would clear on demand, so it's a few GB more on the boot disk.)
    var shownFree: UInt64? { workTree.map { $0.totals[Int($0.free)] } ?? volume?.free }

    /// How big the disk the map is of is, by the same count.
    var shownCapacity: UInt64 { workTree?.capacityBytes ?? volume?.capacity ?? 0 }

    /// Where Backup's files go, while it's connected.
    var destinationDrive: DriveInfo? { backup.destination.flatMap { connected($0.drive) } }

    /// The locations Backup has used, first in the right capsule's list: each as its drive is now, connected or not.
    var usedLocations: [BackupDestination] {
        let current = backup.destination
        var out: [BackupDestination] = []
        for var place in backup.usedLocations {
            if let now = connected(place.drive) { place.drive = now } else { place.drive.isConnected = false }
            // The same name in the same place twice, as a drive formatted again is: one row, the one in use, or connected.
            if let at = out.firstIndex(where: { $0.title == place.title && $0.root == place.root }) {
                let inUse = { (p: BackupDestination) in current.map(p.isSame) ?? false }
                if !inUse(out[at]), inUse(place) || (place.drive.isConnected && !out[at].drive.isConnected) { out[at] = place }
            } else {
                out.append(place)
            }
        }
        return out
    }

    /// The rest of the right capsule's list: the drives connected now that no used location is on.
    var otherDrives: [DriveInfo] {
        let used = backup.usedLocations
        return drives.filter { drive in !used.contains { $0.drive.isSame(as: drive) } }
    }

    /// Why a drive can't be where Backup's files go, or nil when it can.
    func whyNotDestination(_ drive: DriveInfo) -> String? {
        if let source = sourceDrive, drive.isSame(as: source) { return UIText.Drives.diskShown }
        if drive.mountPath == volume?.mountPath { return UIText.Drives.diskShown }
        if drive.isReadOnly { return UIText.Drives.readOnly }
        return nil
    }

    func chooseDestination(_ drive: DriveInfo, folder: String = "") {
        guard !isCleaning, whyNotDestination(drive) == nil else { return }
        // Picks on another drive's half don't carry over.
        if backup.destination.map({ !$0.drive.isSame(as: drive) }) ?? false { backup.drivePicks = nil }
        backup.use(BackupDestination(drive: drive, folder: folder))
        saveBackup()
        // Both disks, with this one.
        if mode == .backup, showDriveSide || showGhosts { applyGhosts() }
    }

    /// Choose Folder…: any folder as where Backup's files go, on a drive or a server's share, starting where they go now.
    func chooseDestinationFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = UIText.Drives.choosePanelButton
        panel.message = UIText.Drives.choosePanelMessage(BackupPaths.macFolder)
        panel.directoryURL = URL(fileURLWithPath: backup.destination.flatMap { connected($0.drive) != nil ? $0.root : nil } ?? "/Volumes")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let why = chooseDestination(folder: url.path) { showTip(why) }
    }

    /// A folder as where Backup's files go, wherever it's mounted. Says why not when it can't be.
    @discardableResult
    func chooseDestination(folder path: String) -> String? {
        guard !isCleaning else { return UIText.Messages.headroomIsBusy }
        // Spelled as the system spells it, so it reads from the top of its drive: /tmp is /private/tmp.
        let real = PathMath.canonical(path)
        guard let holder = DriveInfo.holding(real) else { return UIText.Messages.thatFolderIsntThere }
        switch whyNotDestination(holder) {
        case UIText.Drives.diskShown?: return UIText.Messages.chooseAFolderOnAnother
        case UIText.Drives.readOnly?: return UIText.Messages.driveIsReadOnly(holder.name)
        case let why?: return why
        case nil: break
        }
        guard let folder = BackupPaths.folder(real, onDriveAt: PathMath.canonical(holder.mountPath)) else {
            return UIText.Messages.thatFolderIsntThere
        }
        // A drive the Finder doesn't list joins the ones Backup knows are there.
        if connected(holder) == nil { drives.append(holder) }
        chooseDestination(holder, folder: folder)
        return nil
    }

    // MARK: Big files

    /// How old a big file has to be for Backup's list, in days, 0 for any age: the age chosen over the list, or in Changes,
    /// where the list has no picker of its own, the Untouched window chosen there. A Changes window of what changed lately
    /// leaves out nothing.
    private var backupAgeShown: Int {
        guard view == .changes else { return backupAge }
        if case .untouched(let days) = changeWindow { return days }
        return 0
    }

    /// Backup's list of big files as the panel shows it: what's offered here, less what's selected already and what's on
    /// the drive already, which isn't waiting to go.
    func backupCandidatesWaiting() -> [UInt32] {
        guard let tree = workTree else { return [] }
        return backupCandidates().filter { node in
            guard let path = tree.path(node) else { return false }
            return !backup.has(PathMath.visible(path)) && !isBackedUp(path)
        }
    }

    /// Files in the folder you're in that Backup offers: at least `BackupState.smallest`, yours to move, and at least as old as
    /// the age chosen. Largest first.
    func backupCandidates() -> [UInt32] {
        guard let tree = workTree, !tree.isPartial else { return [] }
        // With both sides on screen, the folder they were drawn for: the picture's own numbers aren't the map's.
        let here = showsPair ? (focusBeforePair ?? 0) : focus
        guard Int(here) < tree.count else { return [] }
        let age = backupAgeShown
        if let memo = backupCandidatesMemo, memo.map === tree, memo.focus == here, memo.age == age { return memo.rows }
        let start = Int(tree.dfsIn[Int(here)]), size = Int(tree.dfsSize[Int(here)])
        let before = age == 0 ? UInt32.max : UInt32(clamping: Int(Date().timeIntervalSince1970) - age * 86_400)
        let trash = trashNode(in: tree)
        var rows: [UInt32] = []
        for i in 1..<tree.count {
            let n = tree.nodes[i]
            guard n.flags & (NodeFlag.directory | NodeFlag.synthetic | NodeFlag.gone | NodeFlag.alias) == 0, n.bytes >= BackupState.smallest else {
                continue
            }
            let at = Int(tree.dfsIn[i])
            guard at >= start, at < start + size else { continue }
            let id = UInt32(i)
            if let trash, tree.isInside(id, trash) { continue }
            if n.modTime > before { continue }
            rows.append(id)
        }
        rows.sort { tree.totals[Int($0)] > tree.totals[Int($1)] }
        // What isn't yours to move, or lives inside something macOS shows as one thing, isn't offered.
        let offered = Array(
            rows.lazy.filter { id in
                guard let path = tree.path(id) else { return false }
                let visible = PathMath.visible(path)
                return Safety.canTrash(path) && !self.backup.isKept(visible)
            }.prefix(300))
        backupCandidatesMemo = BackupCandidatesMemo(map: tree, focus: here, age: age, rows: offered)
        return offered
    }

    var backupBytes: UInt64 { backup.items.reduce(0) { $0 &+ $1.bytes } }

    /// What to know before moving it: a file with another hard link, or a clone, frees nothing while its other copy stays,
    /// and the drive's file system may not hold it.
    func backupWarning(_ item: BackupItem) -> String? {
        if let drive = backup.destination?.drive, let largest = drive.largestFile, item.bytes > largest {
            return UIText.Inspector.Backup.tooBigFor(drive.fileSystemTitle)
        }
        if let memo = backupWarningMemo, memo.version == treeVersion, let said = memo.said[item.path] { return said }
        let said = linkWarning(item)
        if backupWarningMemo?.version != treeVersion { backupWarningMemo = (treeVersion, [:]) }
        backupWarningMemo?.said[item.path] = said
        return said
    }

    private func linkWarning(_ item: BackupItem) -> String? {
        guard let tree = workTree, let node = tree.find(path: item.path) ?? tree.find(visible: item.path) else { return nil }
        let gain = AgentLook.gain(of: node, in: tree)
        guard let shared = gain["shared_with_other_copies"] as? [String: Any] else { return nil }
        let place = (shared["paths"] as? [String])?.first.map(DiskTree.friendly)
        return UIText.Inspector.Backup.freesNothingWith(place)
    }

    /// What Backup's list comes to, taken together: a file with a hard link or a clone elsewhere frees nothing while that
    /// stays, and when it's selected too, the two free their bytes once.
    func backupSummary() -> BackupSummary {
        let items = backup.items
        var hasher = Hasher()
        hasher.combine(treeVersion)
        for item in items { hasher.combine(item.path) }
        let key = hasher.finalize()
        if let memo = backupSummaryMemo, memo.key == key { return memo.summary }
        var out = BackupSummary(files: items.count, bytes: items.reduce(0) { $0 &+ $1.bytes })
        var nodes: [UInt32] = [], pathOf: [UInt32: String] = [:], unmapped: UInt64 = 0
        if let tree = workTree {
            for item in items {
                if let node = tree.find(visible: item.path) ?? tree.find(path: item.path) {
                    nodes.append(node)
                    pathOf[node] = item.path
                } else {
                    unmapped &+= item.bytes
                }
            }
            let effect = Accounting.effect(of: nodes, except: [], in: tree)
            out.frees = effect.total &+ unmapped
            // A file that looks as if it frees little is asked again: what all of it frees, with and without it. The second path
            // of a hard link, whose first is selected too, frees its share that way.
            for (node, path) in pathOf where (effect.perTop[node] ?? 0) < max(1_000_000, tree.totals[Int(node)] / 20) {
                let without = Accounting.effect(of: nodes.filter { $0 != node }, except: [], in: tree).total
                if effect.total &- min(effect.total, without) < 1_000_000 { out.freesNothing.insert(path) }
            }
        } else {
            out.frees = out.bytes
        }
        backupSummaryMemo = (key, out)
        return out
    }

    /// What would stop Backup from running now, and what it would take.
    func backupReady() -> (items: [BackupItem], problem: String?) {
        guard let destination = backup.destination else { return ([], UIText.Inspector.Backup.chooseADrive) }
        guard let drive = connected(destination.drive) else { return ([], UIText.Inspector.Backup.connect(destination.drive.name)) }
        if let why = whyNotDestination(drive) { return ([], why == UIText.Drives.diskShown ? UIText.Inspector.Backup.chooseAnotherDrive : why) }
        var items = backup.items.filter { FileManager.default.fileExists(atPath: $0.path) }
        if let largest = drive.largestFile, items.contains(where: { $0.bytes > largest }) {
            items.removeAll { $0.bytes > largest }
            if items.isEmpty { return ([], UIText.Inspector.Backup.cantHoldOver4GB(drive.name)) }
        }
        // Room for it all, and a little over: a drive that's full to the last byte is one that fails halfway. A hundredth of
        // the drive, between 50 MB and 1 GB.
        let spare = min(max(drive.capacity / 100, 50_000_000), 1_000_000_000)
        let needed = items.reduce(UInt64(0)) { $0 &+ $1.bytes } &+ spare
        if needed > drive.free {
            return ([], UIText.Inspector.Backup.needsRoom(formatBytes(needed), formatBytes(drive.free), drive.name))
        }
        return (items, nil)
    }

    // MARK: Selecting

    /// Selects files for Backup, by path. Only files of at least `BackupState.smallest` that Headroom would let go; something
    /// on Free Up's list is taken off it, since a file is on one list at a time.
    @discardableResult
    func selectForBackup(_ references: [String], agent: String? = nil, reason: String? = nil) -> [AgentPick] {
        guard let tree = workTree else { return references.map { AgentPick(path: $0, outcome: .refused("Headroom has no map yet.")) } }
        guard !isCleaning else { return references.map { AgentPick(path: $0, outcome: .refused("Headroom is busy. Try again when it's done.")) } }
        var tookFromFreeUp: [String] = []
        let note = reason.map { AgentPicks.oneLine($0, most: 140) }
        let movedFrom = Set(movedNotes.map(\.originalPath))
        let picks = references.map { reference -> AgentPick in
            let written = AgentLook.written(reference)
            let node = try? AgentLook.node(reference, in: tree)
            let path = node.flatMap { tree.path($0) }.map(PathMath.visible) ?? PathMath.visible(AgentLook.real(written) ?? written)
            var info = stat()
            guard lstat(path, &info) == 0 else { return AgentPick(path: path, outcome: .refused("Not found.")) }
            guard info.st_mode & S_IFMT == S_IFREG else {
                return AgentPick(
                    path: path, outcome: .refused(info.st_mode & S_IFMT == S_IFDIR ? "Backup moves files, not folders." : "Only files can be moved."))
            }
            guard !MovedNote.isNote(path) else { return AgentPick(path: path, outcome: .refused("That's a note for a moved file.")) }
            guard UInt64(info.st_size) >= BackupState.smallest else {
                return AgentPick(path: path, outcome: .refused("Smaller than \(formatBytes(BackupState.smallest))."))
            }
            guard Safety.canTrash(path), Cleaner.mayAct(on: path) else { return AgentPick(path: path, outcome: .refused("Protected.")) }
            if backup.isKept(path) { return AgentPick(path: path, outcome: .refused("Kept on Mac.")) }
            if backup.has(path) { return AgentPick(path: path, outcome: .asItWas("already selected"), node: node) }
            if movedFrom.contains(path) || FileManager.default.fileExists(atPath: MovedNote.notePath(for: path)) {
                return AgentPick(path: path, outcome: .refused("A file with this name was moved already. Move it back first."))
            }
            if plan.covers(path) {
                plan.takeBack(path)
                tookFromFreeUp.append(path)
            }
            backup.items.append(
                BackupItem(path: path, title: (path as NSString).lastPathComponent, bytes: UInt64(info.st_size), agent: agent, reason: note))
            return AgentPick(path: path, outcome: .selected, node: node)
        }
        if !tookFromFreeUp.isEmpty {
            planChanged()
            showTip(
                tookFromFreeUp.count == 1
                    ? UIText.Messages.removedFromFreeUp((tookFromFreeUp[0] as NSString).lastPathComponent)
                    : UIText.Messages.removedFromFreeUp(count: tookFromFreeUp.count))
        }
        if picks.contains(where: { $0.outcome == .selected }) { backupChanged() }
        return picks
    }

    /// Takes files off Backup's list. An agent can only take back what an agent selected.
    @discardableResult
    func deselectForBackup(_ references: [String], byAgent: Bool = false) -> [AgentPick] {
        let picks = references.map { reference -> AgentPick in
            let written = AgentLook.written(reference)
            let path = PathMath.visible(AgentLook.real(written) ?? written)
            guard let item = backup.items.first(where: { $0.path == path || $0.path == written }) else {
                return AgentPick(path: path, outcome: .asItWas("not selected"))
            }
            if byAgent, item.agent == nil {
                return AgentPick(path: path, outcome: .refused("The user selected this in Headroom, so it's theirs to deselect."))
            }
            backup.items.removeAll { $0.path == item.path }
            return AgentPick(path: item.path, outcome: .deselected)
        }
        if picks.contains(where: { $0.outcome == .deselected }) { backupChanged() }
        return picks
    }

    /// A click on a file in Backup, or Select from its menu: on the list, or off it.
    func toggleBackup(_ node: UInt32) {
        // The picture on screen: with both sides, its numbers aren't the real map's.
        guard let tree, Int(node) < tree.count, !tree.isGhost(node), let raw = tree.path(node) else {
            if let tree, tree.isGhost(node) { showTip(UIText.Messages.alreadyMoved) }
            return
        }
        let path = PathMath.visible(raw)
        if let pair, pair.tree === tree, tree.isInside(node, pair.driveSide) {
            toggleDriveFile(node, in: pair)
            return
        }
        if backup.has(path) {
            deselectForBackup([path])
            return
        }
        if let refused = selectForBackup([path]).first, case .refused(let why) = refused.outcome { showTip(why) }
    }

    /// Space on a folder in Backup: every file in it that Backup takes, or on the drive's half every file in it there. When
    /// they're all selected already, they're all deselected.
    func toggleBackupFolder(_ node: UInt32) {
        guard let tree, Int(node) < tree.count else { return }
        if let pair, pair.tree === tree, pair.isOnDrive(node) {
            let files = pair.driveFiles.filter { tree.isInside($0, node) }.compactMap { pair.driveFile($0) }
            guard !files.isEmpty else { return }
            let picked = Set(driveSelection.map(\.path))
            if files.allSatisfy({ picked.contains($0.path) }) {
                let gone = Set(files.map(\.path))
                driveSelection.removeAll { gone.contains($0.path) }
                showTip(UIText.Messages.deselectedFiles(files.count))
            } else {
                let added = files.filter { !picked.contains($0.path) }
                driveSelection += added
                showTip(UIText.Messages.selectedFiles(added.count))
            }
            refreshRing(.live)
            return
        }
        // On this Mac: the files in it big enough for Backup. What else it won't take, it says no to.
        var paths: [String] = []
        if let pair, pair.tree === tree {
            for file in pair.macFiles
            where tree.isInside(file, node) && max(tree.nodes[Int(file)].bytes, tree.nodes[Int(file)].aliasBytes) >= BackupState.smallest {
                if let rel = pair.rel(of: file) { paths.append(pair.onMac(rel)) }
            }
        } else {
            let start = tree.dfsIn[Int(node)], size = tree.dfsSize[Int(node)]
            for i in 1..<tree.count {
                let n = tree.nodes[i]
                guard tree.dfsIn[i] &- start < size, n.firstChild == 0, n.flags & (NodeFlag.directory | NodeFlag.synthetic | NodeFlag.gone) == 0,
                    max(n.bytes, n.aliasBytes) >= BackupState.smallest, !tree.isGhost(UInt32(i)), let path = tree.path(UInt32(i))
                else { continue }
                paths.append(PathMath.visible(path))
            }
        }
        guard !paths.isEmpty else {
            showTip(UIText.Messages.noFilesOf(formatBytes(BackupState.smallest)))
            return
        }
        if paths.allSatisfy({ backup.has($0) }) {
            deselectForBackup(paths)
            showTip(UIText.Messages.deselectedFiles(paths.count))
        } else {
            let added = selectForBackup(paths.filter { !backup.has($0) }).filter { $0.outcome == .selected }.count
            showTip(UIText.Messages.selectedFiles(added))
        }
    }

    func clearBackup() {
        guard !isCleaning, !backup.items.isEmpty || !driveSelection.isEmpty else { return }
        backup.items = []
        driveSelection = []
        backupChanged()
    }

    // MARK: The drive's half

    func toggleDriveFile(_ node: UInt32, in pair: PairPicture) {
        guard let file = pair.driveFile(node) else { return }
        if let at = driveSelection.firstIndex(where: { $0.path == file.path }) {
            driveSelection.remove(at: at)
        } else {
            driveSelection.append(file)
        }
        refreshRing(.live)
    }

    func deselectDriveFile(_ file: DriveFile) {
        driveSelection.removeAll { $0.path == file.path }
        refreshRing(.live)
    }

    /// Copies files from the drive into the same place in the folder on the Mac, checked against the hash beside each, or
    /// its record when it was moved from here. A file the Mac has already is left alone. The drive keeps its copies.
    func copyToMac(_ files: [DriveFile]) {
        guard !isCleaning, let first = files.first else { return }
        let notes = notesByOriginalPath
        let known = expectedHashes()
        runDriveJob(.copyToMac, title: UIText.Inspector.Backup.copyingFrom(first.driveName), driveName: first.driveName, entries: Self.entries(files))
        {
            index, job in
            let file = files[index]
            let note = notes[file.macPath]
            let expected = note?.sha256 ?? known[file.path] ?? Sidecar.hash(for: file.path)
            let report = Self.reporter(for: job, at: index)
            do {
                // A file that was moved from here gets what its record kept of it.
                let copied = try DriveMover.copy(
                    file.path, to: file.macPath, expected: expected, mode: note?.mode, attributes: note?.attributes ?? [:], toMac: true,
                    stop: job.stop
                ) {
                    report($0.phase, $0.bytes, $0.of)
                }
                // Back where it was: it isn't a moved file any more.
                if let note {
                    note.removeNote()
                    await self.forgetMoved([note])
                }
                return .done(copied.wasThere ? UIText.Inspector.Backup.alreadyOnThisMac : UIText.Inspector.Backup.copied)
            } catch {
                return .failed(DriveMover.failure(error, drive: file.driveName, at: file.path).text)
            }
        } after: { job in
            // What's copied is done with; new files on the Mac, so the map is read again for them.
            let done = Self.doneIDs(of: job)
            self.driveSelection.removeAll { done.contains($0.path) }
            if !done.isEmpty { self.scan() }
        }
    }

    /// Reads files on the drive and compares each with the hash beside it, or its record, or else the Mac's copy.
    func checkOnDrive(_ files: [DriveFile]) {
        guard !isCleaning, let first = files.first else { return }
        let notes = notesByOriginalPath
        let known = expectedHashes()
        runDriveJob(.verify, title: UIText.Inspector.Backup.verifyingTitle, driveName: first.driveName, entries: Self.entries(files)) { index, job in
            let file = files[index]
            var expected = notes[file.macPath]?.sha256 ?? known[file.path] ?? Sidecar.hash(for: file.path)
            if expected == nil, file.place == .both { expected = try? DriveMover.hash(file.macPath, stop: job.stop).hash }
            guard let expected else { return .failed(UIText.Inspector.Backup.noHashToCompareWith) }
            let report = Self.reporter(for: job, at: index)
            guard let found = try? DriveMover.hash(file.path, stop: job.stop, progress: { report(.checking, $0, file.bytes) }) else {
                if job.stop.value { return .failed(UIText.Inspector.Backup.stopped) }
                return .failed(
                    DriveMover.driveIsThere(for: file.path)
                        ? UIText.Inspector.Backup.couldntReadIt : UIText.Inspector.Backup.driveNotConnected(file.driveName))
            }
            return found.hash == expected ? .done(UIText.Inspector.Backup.verified) : .failed(UIText.Inspector.Backup.doesntMatch)
        } after: { _ in
        }
    }

    /// Files on the drive go to the drive's Trash, with the hash beside each. A moved file's record and note go too: they
    /// would point at nothing. Both disks are read again first, not taken from the picture: a file the Mac was to keep a copy of only goes
    /// when the Mac's copy is there and matches, by the hash beside the drive's copy, or else by reading both. Files that
    /// aren't on this Mac are asked about first, by the panel.
    func deleteFromDrive(_ files: [DriveFile]) {
        guard !isCleaning, let first = files.first else { return }
        let notes = notesByOriginalPath
        let known = expectedHashes()
        runDriveJob(
            .deleteFromDrive, title: UIText.Inspector.Backup.deletingFrom(first.driveName), driveName: first.driveName, entries: Self.entries(files)
        ) {
            index, job in
            let file = files[index]
            guard Cleaner.mayAct(on: file.path) else { return .failed(DriveMover.Failure.notAllowed.text) }
            var there = stat()
            guard lstat(file.path, &there) == 0 else { return .failed(UIText.Inspector.Backup.notOnDrive(file.driveName)) }
            if file.place == .both {
                var mine = stat()
                guard lstat(file.macPath, &mine) == 0, mine.st_mode & S_IFMT == S_IFREG else {
                    return .failed(UIText.Inspector.Backup.notOnThisMacAnyMore)
                }
                guard mine.st_size == there.st_size else { return .failed(UIText.Inspector.Backup.macCopyChanged) }
                let report = Self.reporter(for: job, at: index)
                let expected = known[file.path] ?? Sidecar.hash(for: file.path) ?? (try? DriveMover.hash(file.path, stop: job.stop).hash)
                guard let expected, let found = try? DriveMover.hash(file.macPath, stop: job.stop, progress: { report(.checking, $0, file.bytes) })
                else {
                    return .failed(job.stop.value ? UIText.Inspector.Backup.stopped : UIText.Inspector.Backup.couldntReadIt)
                }
                guard found.hash == expected else { return .failed(UIText.Inspector.Backup.macCopyDiffers) }
            }
            do {
                _ = try Cleaner.trash(file.path)
                let beside = Sidecar.path(for: file.path)
                if FileManager.default.fileExists(atPath: beside) { _ = try? Cleaner.trash(beside) }
            } catch {
                return .failed(Cleaner.whyItFailed(error).text)
            }
            if file.place == .moved, let note = notes[file.macPath] {
                note.removeNote()
                await self.forgetMoved([note])
            }
            return .done(UIText.Inspector.Backup.inDriveTrash(file.driveName))
        } after: { job in
            let done = Self.doneIDs(of: job)
            self.driveSelection.removeAll { done.contains($0.path) }
            self.forgetCopies(done)
        }
    }

    /// The moved files on record, by where each was.
    private var notesByOriginalPath: [String: MovedNote] {
        Dictionary(movedNotes.map { ($0.originalPath, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// One entry of a job for each file.
    private static func entries(_ files: [DriveFile]) -> [DriveJob.Entry] {
        files.map { DriveJob.Entry(id: $0.path, title: $0.title, bytes: $0.bytes) }
    }

    /// The entries of a finished job that went as asked.
    private static func doneIDs(of job: DriveJob) -> Set<String> {
        Set(job.entries.filter { if case .done = $0.step { true } else { false } }.map(\.id))
    }

    /// How far one entry of a job has got, said at most ten times a second: it's reported far more often than that.
    nonisolated private static func reporter(for job: DriveJob, at index: Int) -> (DriveMover.Progress.Phase, UInt64, UInt64) -> Void {
        let pace = Pace()
        return { phase, bytes, size in
            guard pace.isDue() else { return }
            Task { @MainActor in job.progress(index, phase: phase, bytes: bytes, of: size) }
        }
    }

    // MARK: Hashes, kept on the Mac

    /// What files on Backup's drive should hash to, by where they are on it now: from the records of what was moved there
    /// and of what was copied.
    private func expectedHashes() -> [String: String] {
        var out: [String: String] = [:]
        for note in movedNotes {
            if let drive = drive(of: note) { out[note.pathOnDrive(mountedAt: drive.mountPath)] = note.sha256 }
        }
        if let destination = backup.destination, let drive = connected(destination.drive) {
            for copy in backup.copies ?? [] where copy.driveID == drive.id { out[drive.mountPath + "/" + copy.path] = copy.sha256 }
        }
        return out
    }

    /// Keeps the hash of a file copied to a drive, which leaves no note.
    func recordCopy(_ target: String, on drive: DriveInfo, hash: String, size: UInt64) {
        let path = BackupPaths.fromDriveTop(target, mount: drive.mountPath)
        var copies = (backup.copies ?? []).filter { !($0.driveID == drive.id && $0.path == path) }
        copies.append(CopiedFile(driveID: drive.id, path: path, sha256: hash, size: size, copied: Date()))
        backup.copies = copies
        saveBackup()
    }

    /// Forgets copies that are gone from the drive, by where they were on it.
    private func forgetCopies(_ paths: Set<String>) {
        guard let drive = destinationDrive, var copies = backup.copies, !paths.isEmpty else { return }
        let before = copies.count
        copies.removeAll { $0.driveID == drive.id && paths.contains(drive.mountPath + "/" + $0.path) }
        guard copies.count != before else { return }
        backup.copies = copies.isEmpty ? nil : copies
        saveBackup()
    }

    // MARK: What can be done with what's selected

    /// One thing Backup can do with what's selected, and how many files and how much it's for. `blocked` says why it can't
    /// run now.
    struct BackupAction: Identifiable {
        enum Kind: String { case move, copy, keep, copyToMac, verify, delete }
        var kind: Kind
        var title: String
        var files: Int
        var bytes: UInt64
        var blocked: String?
        /// When it's for some of what's selected, not all: then it says how many.
        var partial = false
        var id: String { kind.rawValue }
        var detail: String { UIText.Inspector.Backup.actionFiles(files, formatBytes(bytes)) }
    }

    /// What fits the selection: for files on this Mac, Move, Copy and Keep on Mac; for files picked on the drive's half, Copy
    /// to Mac (for what this Mac doesn't have), Verify and Delete.
    var backupActions: [BackupAction] {
        var out: [BackupAction] = []
        let drive = backup.destination?.drive.name
        let items = backup.items
        if !items.isEmpty {
            let ready = backupReady()
            let bytes = items.reduce(UInt64(0)) { $0 &+ $1.bytes }
            // What would go now, or while it can't, everything that's selected.
            let going = ready.problem == nil ? ready.items : items
            let goingBytes = going.reduce(UInt64(0)) { $0 &+ $1.bytes }
            out.append(
                BackupAction(
                    kind: .move, title: UIText.Inspector.Backup.moveTo(drive), files: going.count, bytes: goingBytes, blocked: ready.problem,
                    partial: going.count < items.count))
            out.append(
                BackupAction(
                    kind: .copy, title: UIText.Inspector.Backup.copyTo(drive), files: going.count, bytes: goingBytes, blocked: ready.problem,
                    partial: going.count < items.count))
            out.append(BackupAction(kind: .keep, title: UIText.Inspector.Backup.keepOnMac, files: items.count, bytes: bytes))
        }
        let picks = driveSelection
        if let first = picks.first {
            let unplugged = destinationDrive == nil ? UIText.Inspector.Backup.connect(first.driveName) : nil
            let back = picks.filter { $0.place == .onlyDrive || $0.place == .moved }
            if !back.isEmpty {
                out.append(
                    BackupAction(
                        kind: .copyToMac, title: UIText.Inspector.Backup.copyToMac, files: back.count, bytes: back.reduce(0) { $0 &+ $1.bytes },
                        blocked: unplugged,
                        partial: back.count < picks.count))
            }
            let bytes = picks.reduce(UInt64(0)) { $0 &+ $1.bytes }
            out.append(BackupAction(kind: .verify, title: UIText.Inspector.Backup.verify, files: picks.count, bytes: bytes, blocked: unplugged))
            out.append(
                BackupAction(
                    kind: .delete, title: UIText.Inspector.Backup.deleteFrom(first.driveName), files: picks.count, bytes: bytes, blocked: unplugged))
        }
        return out
    }

    /// Runs an action. Delete asks first, in the panel, for anything this Mac doesn't also have.
    func perform(_ action: BackupAction) {
        guard action.blocked == nil, !isCleaning else { return }
        switch action.kind {
        case .move: runBackup(copyOnly: false)
        case .copy: runBackup(copyOnly: true)
        case .keep: for item in backup.items { keepOnMac(item.path, true) }
        case .copyToMac: copyToMac(driveSelection.filter { $0.place == .onlyDrive || $0.place == .moved })
        case .verify: checkOnDrive(driveSelection)
        case .delete: deleteFromDrive(driveSelection)
        }
    }

    /// Whether Delete needs a yes first: something picked on the drive isn't on this Mac too.
    var deleteNeedsAsking: Bool { driveSelection.contains { $0.place != .both } }

    /// Selects everything in the folder that's only on this Mac, as far as Backup takes it: files of at least
    /// `BackupState.smallest`.
    func selectOnlyOnMac() {
        guard let pair, pair.tree === tree else { return }
        let picks = selectForBackup(pair.macPaths(in: .onlyMac))
        let added = picks.filter { $0.outcome == .selected }.count
        let small = picks.filter { if case .refused(let why) = $0.outcome { why.hasPrefix("Smaller") } else { false } }.count
        showTip(
            small > 0
                ? UIText.Messages.selectedFiles(added, leftOut: small, under: formatBytes(BackupState.smallest))
                : UIText.Messages.selectedFiles(added))
    }

    func keepOnMac(_ path: String, _ keep: Bool) {
        if keep {
            if !backup.keep.contains(path) { backup.keep.append(path) }
            backup.items.removeAll { PathMath.isInside($0.path, path) }
        } else {
            backup.keep.removeAll { $0 == path }
        }
        backupCandidatesMemo = nil
        backupChanged()
    }

    /// Backup's list changed: it's written down, and the ring shows it.
    private func backupChanged() {
        saveBackup()
        planner = nil
        if mode == .backup { refreshRing(.live) }
    }

    /// What the ring stripes in Backup: the files on its list.
    func backupPlanned() -> RingLayout.Marker {
        // Found in the picture that's drawn, whose numbers may not be the real map's.
        guard let tree, !backup.items.isEmpty || !driveSelection.isEmpty else { return { _ in false } }
        let showsBoth = pair?.tree === tree
        // On both disks the Mac's files are found by where they are from the folder; the picture has its own numbers.
        var nodes = backup.items.compactMap { item in
            showsBoth ? pair?.macNode(for: item.path) : tree.find(visible: item.path) ?? tree.find(path: item.path)
        }
        // And on the drive's half, what's picked there.
        if let pair, showsBoth {
            nodes += driveSelection.compactMap { pair.driveNode(path: $0.path) }
        }
        guard !nodes.isEmpty else { return { _ in false } }
        let set = NodeSet(nodes, in: tree)
        return { node in set.contains(node) }
    }

    /// One list at a time: whatever Free Up now has is taken off Backup's.
    func takeOffBackupWhatFreeUpHas() {
        let taken = backup.items.filter { plan.covers($0.path) }
        guard !taken.isEmpty else { return }
        backup.items.removeAll { plan.covers($0.path) }
        saveBackup()
        showTip(taken.count == 1 ? UIText.Messages.removedFromBackup(taken[0].title) : UIText.Messages.removedFromBackup(count: taken.count))
    }

    // MARK: Moved files

    /// What's on record of the files moved to drives, and then the notes on the disk: the ones Headroom knows of, and any
    /// Spotlight knows that were written on another Mac or have moved with their folder. A note with no record gets one,
    /// and a record follows a note that moved (`MovedNote.reconciled`). A record whose note isn't found stays as it is.
    private func loadMoved() {
        let kept = MovedStore.load()
        leavesNotes = kept?.leavesNotes ?? true
        // What's on record is there at once: looking for notes takes a moment, and takes none of it away.
        movedNotes = kept?.files ?? []
        let places = Set(backup.notes).union(movedNotes.map(\.notePath))
        let scripted = ScriptRunner.path != nil
        Task.detached(priority: .utility) {
            var paths = places
            if !scripted { paths.formUnion(Self.spotlightNotes()) }
            let found = paths.compactMap { MovedNote.read(at: $0) }
            await MainActor.run { self.take(notes: found) }
        }
    }

    /// The notes found on the disk, matched to what's on record.
    private func take(notes found: [MovedNote]) {
        // A file moved back in the moment the looking took has no note any more: the one read then mustn't get it a record.
        let known = Set(movedNotes.map(\.fileKey))
        let found = found.filter { known.contains($0.fileKey) || $0.hasNote }
        let now = MovedNote.reconciled(movedNotes, with: found)
        let fileAt = Dictionary(now.map { ($0.notePath, $0.fileKey) }, uniquingKeysWith: { a, _ in a })
        noteFiles = Set(found.filter { fileAt[$0.notePath] == $0.fileKey }.map(\.notePath))
        if now != movedNotes {
            movedNotes = now
            saveMoved()
        }
        if showGhosts { applyGhosts() }
    }

    /// Writes down what's on record of moved files. `backup.json` goes on keeping where their notes are, as it did before
    /// records were kept, for a version of Headroom from then, and with them any place it had whose folder isn't there now,
    /// as on a disk that's unplugged: a note there is looked for again next time.
    private func saveMoved() {
        guard !HiddenNames.isOn else { return }
        MovedStore.save(MovedState(files: movedNotes, leavesNotes: leavesNotes ? nil : false))
        let own = Set(movedNotes.map(\.notePath))
        let unread = backup.notes.filter {
            !own.contains($0) && !FileManager.default.fileExists(atPath: ($0 as NSString).deletingLastPathComponent)
        }
        let places = own.sorted() + unread
        guard places != backup.notes else { return }
        backup.notes = places
        saveBackup()
    }

    /// A file that has just been copied to its drive and proved goes on record, before its original goes to the Trash.
    func rememberMoved(_ file: MovedNote) {
        movedNotes.removeAll { $0.fileKey == file.fileKey }
        movedNotes.append(file)
        if leavesNotes { noteFiles.insert(file.notePath) }
        saveMoved()
    }

    /// Takes moved files off record: each is back where it was, or gone from its drive. Nothing else takes one off.
    func forgetMoved(_ files: [MovedNote]) {
        let keys = Set(files.map(\.fileKey))
        guard movedNotes.contains(where: { keys.contains($0.fileKey) }) else { return }
        movedNotes.removeAll { keys.contains($0.fileKey) }
        noteFiles.subtract(files.map(\.notePath))
        saveMoved()
    }

    /// Remove from List: Headroom forgets a moved file. The file stays on its drive, and its note, when it has one, goes to
    /// the Trash, or it would be found again.
    func removeFromMoved(_ file: MovedNote) {
        guard !isCleaning else {
            showTip(UIText.Messages.headroomIsBusy)
            return
        }
        if file.hasNote, Cleaner.mayAct(on: file.notePath) { _ = try? Cleaner.trash(file.notePath) }
        dropGhosts()
        forgetMoved([file])
        applyGhosts()
    }

    // MARK: Notes

    /// View › Leave Notes for Moved Files. Turning it off takes the notes there are away too, and asks first.
    func setLeavesNotes(_ on: Bool) {
        guard on != leavesNotes else { return }
        guard !isCleaning else {
            showTip(UIText.Messages.headroomIsBusy)
            return
        }
        if on {
            leavesNotes = true
            saveMoved()
            writeNotes()
        } else if noteFiles.isEmpty {
            leavesNotes = false
            saveMoved()
        } else {
            notesAskedAbout = noteFiles.count
            asksRemoveNotes = true
        }
    }

    /// Notes are off from now on, and the note of every moved file goes to the Trash. The files stay on record, so they stay
    /// in Moved and can be moved back.
    func removeNotes() {
        guard leavesNotes, !isCleaning else { return }
        leavesNotes = false
        saveMoved()
        let files = movedNotes
        afterNotes {
            var left: Set<String> = []
            for file in files where file.hasNote {
                if (try? Cleaner.trash(file.notePath)) == nil { left.insert(file.notePath) }
            }
            let stayed = left
            await MainActor.run {
                self.noteFiles = stayed
                if !stayed.isEmpty { self.showTip(UIText.Messages.notesNotRemoved(stayed.count), for: 8) }
            }
        }
    }

    /// Writes the note of every moved file that has none, where the file was, when that folder is still there.
    private func writeNotes() {
        let files = movedNotes
        afterNotes {
            var there: Set<String> = []
            for file in files {
                let folder = (file.notePath as NSString).deletingLastPathComponent
                if file.hasNote || (FileManager.default.fileExists(atPath: folder) && (try? DriveMover.writeNote(file)) != nil) {
                    there.insert(file.notePath)
                }
            }
            let written = there
            await MainActor.run { self.noteFiles = written }
        }
    }

    /// Runs one change to all the notes after the one before it, so off and on in a hurry end as they were asked.
    private func afterNotes(_ work: @escaping @Sendable () async -> Void) {
        let before = notesTask
        notesTask = Task.detached(priority: .userInitiated) {
            await before?.value
            await work()
        }
    }

    nonisolated private static func spotlightNotes() -> [String] {
        let find = Process()
        find.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        find.arguments = ["-onlyin", NSHomeDirectory(), "kMDItemFSName == '*.\(MovedNote.ext)'"]
        let out = Pipe()
        find.standardOutput = out
        find.standardError = FileHandle.nullDevice
        guard (try? find.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        find.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init).filter(MovedNote.isNote)
    }

    func setShowDriveSide(_ on: Bool) { setShown(\.showDriveSide, on) }

    func setShowGhosts(_ on: Bool) { setShown(\.showGhosts, on) }

    /// Turning on what Backup's map shows takes you there.
    private func setShown(_ setting: ReferenceWritableKeyPath<AppModel, Bool>, _ on: Bool) {
        guard on != self[keyPath: setting] else { return }
        self[keyPath: setting] = on
        if on { setMode(.backup); setView(.map) }
        applyGhosts()
    }

    /// The drive a note's file is on, while it's connected.
    func drive(of note: MovedNote) -> DriveInfo? {
        drives.first { drive in
            if let id = note.driveID, let uuid = drive.uuid { return id == uuid }
            return drive.name == note.driveName
        }
    }

    /// Copies moved files back from their drive to where they were, proves each against its record, then takes the record
    /// and the note away. The drive keeps its copy.
    func bringBack(_ notes: [MovedNote]) {
        let ready = notes.filter { drive(of: $0) != nil }
        guard !isCleaning, !ready.isEmpty else {
            if let first = notes.first { showTip(UIText.Messages.connectFirst(first.driveName)) }
            return
        }
        runNoteJob(.bringBack, title: UIText.Inspector.Backup.movingBackFrom(ready[0].driveName), notes: ready) { note, job, index in
            guard let drive = await self.drive(of: note) else { return .failed(UIText.Inspector.Backup.driveNotConnected(note.driveName)) }
            let report = Self.reporter(for: job, at: index)
            do {
                _ = try DriveMover.bringBack(note, from: drive, stop: job.stop) { report($0.phase, $0.bytes, $0.of) }
            } catch {
                return .failed(DriveMover.failure(error, drive: drive.name, at: note.pathOnDrive(mountedAt: drive.mountPath)).text)
            }
            note.removeNote()
            await self.forgetMoved([note])
            return .done(UIText.Inspector.Backup.movedBack)
        }
    }

    /// Reads moved files on their drive again and compares each with its record and the hash beside it.
    func verifyMoved(_ notes: [MovedNote]) {
        guard !isCleaning, !notes.isEmpty else { return }
        runNoteJob(.verify, title: UIText.Inspector.Backup.verifyingTitle, notes: notes) { note, job, index in
            let report = Self.reporter(for: job, at: index)
            let found = DriveMover.verify(note, on: await self.drive(of: note), stop: job.stop) { report(.checking, $0, note.size) }
            return found == .fine ? .done(found.text) : found == .stopped ? .stopped : .failed(found.text)
        }
    }

    /// The last copy of each, on its drive, goes to that drive's Trash, with its hash, its record and its note. Only after
    /// you've said yes to it: this is the one step that can leave nothing behind.
    func deleteLastCopy(_ notes: [MovedNote]) {
        guard !isCleaning, !notes.isEmpty else { return }
        runNoteJob(.deleteFromDrive, title: UIText.Inspector.Backup.deletingFrom(notes[0].driveName), notes: notes) { note, _, _ in
            guard let drive = await self.drive(of: note) else { return .failed(UIText.Inspector.Backup.driveNotConnected(note.driveName)) }
            let path = note.pathOnDrive(mountedAt: drive.mountPath)
            do {
                if FileManager.default.fileExists(atPath: path) { _ = try Cleaner.trash(path) }
                let beside = Sidecar.path(for: path)
                if FileManager.default.fileExists(atPath: beside) { _ = try? Cleaner.trash(beside) }
            } catch {
                return .failed(Cleaner.whyItFailed(error).text)
            }
            note.removeNote()
            await self.forgetMoved([note])
            return .done(UIText.Inspector.Backup.inDriveTrash(drive.name))
        }
    }

    /// Runs one piece of work per moved file, one at a time.
    private func runNoteJob(
        _ kind: DriveJob.Kind, title: String, notes: [MovedNote],
        work: @escaping @Sendable (MovedNote, DriveJob, Int) async -> DriveJob.Step
    ) {
        runDriveJob(
            kind, title: title, driveName: notes[0].driveName,
            entries: notes.map { DriveJob.Entry(id: $0.notePath, title: $0.name, bytes: $0.size) }
        ) { index, job in
            await work(notes[index], job, index)
        } after: { job in
            // Something came back, or its record went: the map is read again for it.
            if kind == .bringBack, job.doneCount > 0 { self.scan() }
        }
    }

    /// Runs one piece of work per entry, one at a time, then tidies up and says how it went.
    private func runDriveJob(
        _ kind: DriveJob.Kind, title: String, driveName: String, entries: [DriveJob.Entry],
        work: @escaping @Sendable (Int, DriveJob) async -> DriveJob.Step, after: @escaping @MainActor (DriveJob) -> Void
    ) {
        dropGhosts()
        let job = DriveJob(kind: kind, title: title, driveName: driveName, entries: entries)
        driveJob = job
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: title)
        Task {
            defer { ProcessInfo.processInfo.endActivity(activity) }
            for index in entries.indices {
                if job.stop.value { break }
                job.begin(index)
                let step = await Task.detached(priority: .userInitiated) { await work(index, job) }.value
                job.finish(index, step)
            }
            job.end()
            if quitIfWaiting() { return }
            after(job)
            showTip(job.summary, for: 8)
            refreshDrives()
            applyGhosts()
        }
    }

    /// Puts away a finished run's results.
    func dismissDriveJob() {
        guard driveJob?.isRunning == false else { return }
        driveJob = nil
    }
}
