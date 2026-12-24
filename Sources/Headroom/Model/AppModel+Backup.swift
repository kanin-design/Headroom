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
        dropGoneFromBackup()
    }

    /// What was selected and has since been deleted outside Headroom leaves the selection, instead of staying on it.
    func dropGoneFromBackup() {
        if backup.dropGone(PathMath.isGone) { backupChanged() }
    }

    func saveBackup() {
        guard !HiddenNames.isOn else { return }
        BackupStore.save(backup) { [weak self] _ in
            self?.showTip(UIText.Messages.couldntSaveSelection, for: 8)
        }
    }

    /// What the disk on screen is called as the one things are moved from.
    var sourceName: SourceName { volume?.sourceName ?? .mac }

    // MARK: Drives

    func refreshDrives() {
        // At launch they were listed while the window was being made.
        takeDrives(LaunchReads.takeConnectedDrives() ?? DriveInfo.connected())
    }

    /// The same without holding up the window, for a switch to Backup: macOS takes several milliseconds to say what's free,
    /// and far longer for a disk that's asleep. A disk plugged in or out is heard at once (`volumesChanged`), so all that can
    /// be a moment late is how much is free.
    func refreshDrivesSoon() {
        let asked = driveReads
        Task {
            let now = await Task.detached(priority: .userInitiated) { DriveInfo.connected() }.value
            // They were read again meanwhile, as when a disk was plugged in: that's newer.
            guard asked == driveReads else { return }
            takeDrives(now)
            redrawIfDriveCameOrWent()
        }
    }

    /// Backup's drive plugged in or out: its half is read again, or drawn from what was read there last.
    func redrawIfDriveCameOrWent() {
        if showDriveSide, mode == .backup, let pair, pair.online != (backup.destination.flatMap { connected($0.drive) } != nil) { applyGhosts() }
    }

    private func takeDrives(_ listed: [DriveInfo]) {
        driveReads += 1
        var now = listed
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
        let folder = Self.backupFolder(of: BackupDestination(drive: drive, folder: destination.folder))
        backupFoldersRead.insert(drive.id)
        Task.detached(priority: .utility) {
            guard drive.containsMountedFile(folder) else { return }
            _ = DriveListings.readAndRecord(folder, on: drive)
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

    /// The files the list shows: past the first eighty, it says how many more there are.
    var backupFilesListed: [UInt32] { Array(backupCandidatesWaiting().prefix(BackupState.mostListed)) }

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
        func consider(_ id: UInt32) {
            let n = tree.nodes[Int(id)]
            guard n.flags & (NodeFlag.directory | NodeFlag.synthetic | NodeFlag.gone | NodeFlag.alias) == 0,
                n.bytes >= BackupState.smallest, n.modTime <= before
            else { return }
            if let trash, tree.isInside(id, trash) { return }
            rows.append(id)
        }
        if here != 0, size < tree.count / 16 {
            consider(here)
            for id in tree.descendants(of: here) { consider(id) }
        } else {
            for i in 1..<tree.count {
                let at = Int(tree.dfsIn[i])
                if at >= start, at < start + size { consider(UInt32(i)) }
            }
        }
        rows.sort {
            let a = tree.totals[Int($0)], b = tree.totals[Int($1)]
            return a != b ? a > b : $0 < $1
        }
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
        backupWarningMemo?.said[item.path] = .some(said)
        return said
    }

    private func linkWarning(_ item: BackupItem) -> String? {
        guard let tree = workTree, let node = tree.find(path: item.path) ?? tree.find(visible: item.path) else { return nil }
        let gain = Accounting.gain(of: node, in: tree)
        guard gain.shared >= 1_000_000 else { return nil }
        let place = gain.otherPlaces.first.flatMap { tree.path($0) }.map(PathMath.visible).map(DiskTree.friendly)
        return UIText.Inspector.Backup.freesNothingWith(place)
    }

    /// What Backup's list comes to, taken together: a file with a hard link or a clone elsewhere frees nothing while that
    /// stays, and when it's selected too, the two free their bytes once.
    func backupSummary() -> BackupSummary {
        let items = backup.items
        if let memo = backupSummaryMemo, memo.version == treeVersion, memo.items == items { return memo.summary }
        let result = BackupSummary.calculate(items, in: workTree)
        backupSummaryMemo = (treeVersion, items, result)
        return result
    }

    /// What would stop Backup from running now, and what it would take.
    func backupReady() -> (items: [BackupItem], problem: String?) {
        guard let destination = backup.destination, RelativePath.isValid(destination.folder, allowRoot: true) else {
            return ([], UIText.Inspector.Backup.chooseADrive)
        }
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

    // MARK: What can be done with what's selected

    /// One thing Backup can do with what's selected, and how many files and how much it's for. `blocked` says why it can't
    /// run now.
    struct BackupAction: Identifiable {
        enum Kind: String {
            case move, copy, keep, copyToMac, verify, delete
            /// For files picked on the drive's half, not on this Mac.
            var isForDrive: Bool { self == .copyToMac || self == .verify || self == .delete }
        }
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
            out.append(BackupAction(kind: .keep, title: UIText.Inspector.Backup.keepOn(sourceName.inAction), files: items.count, bytes: bytes))
        }
        let picks = driveSelection
        if let first = picks.first {
            let unplugged = destinationDrive == nil ? UIText.Inspector.Backup.connect(first.driveName) : nil
            let back = picks.filter { $0.place == .onlyDrive || $0.place == .moved }
            if !back.isEmpty {
                out.append(
                    BackupAction(
                        kind: .copyToMac, title: UIText.Inspector.Backup.copyBack(to: sourceName.inAction), files: back.count,
                        bytes: back.reduce(0) { $0 &+ $1.bytes },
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
}
