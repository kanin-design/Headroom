import AppKit
import Observation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

@MainActor
final class PairWork {
    var pairTask: Task<Void, Never>?
    /// Both disks for the folder you're in, made ahead in Free Up or kept from when Backup was last on screen, so switching
    /// to Backup shows them at once. Only with the drive unplugged, when its half is what was read there last: one plugged
    /// in is read when Backup asks, not again and again as you go through folders in Free Up.
    var readyPair: ReadyPair?
    var readyPairTask: Task<Void, Never>?
    /// The picture of both disks on screen, and what it was made from.
    var pairShown: ReadyPair?
    func cancelPending() {
        pairTask?.cancel()
        readyPairTask?.cancel()
        readyPair = nil
    }

    func discard() {
        cancelPending()
        pairShown = nil
    }
}

extension AppModel {
    /// The real map, without ghosts: what everything that counts, selects or changes anything goes by.
    var workTree: DiskTree? { bareTree ?? tree }

    /// Draws moved files where they were, in Backup, when Show Moved Files is on, or takes them away again. The picture
    /// with them is for looking at: a clean, a move, a scan or another view puts the real map back first.
    /// Says whether it drew a new picture. `refreshed`: the map was just read again, or the drive has new files, so both
    /// disks of the same folder glide.
    @discardableResult func applyGhosts(refreshed: Bool = false) -> Bool {
        guard let real = workTree else { return false }
        // Both disks are Backup's own picture, in Map and Backed Up.
        let inBackup = mode == .backup && (view == .map || view == .copies) && !isCleaning && !real.isPartial
        if inBackup, showDriveSide, let destination = backup.destination {
            // Unplugged, the drive's half is what was read there last.
            let drive = connected(destination.drive)
            return showPair(
                of: real, on: drive.map { BackupDestination(drive: $0, folder: destination.folder) } ?? destination, online: drive != nil,
                refreshed: refreshed)
        }
        pairWork.pairTask?.cancel()
        let wasPair = pair != nil
        if wasPair { keepPairShown() }
        pair = nil
        // Whatever was on screen, the real map or a picture made from it, what follows reads the one that's there now.
        var changed = false
        if wasPair, tree !== real {
            installTree(real)
            // What was noted in the picture of both sides is numbered for it, not for the map.
            selected = nil
            trail = []
            if let back = focusBeforePair, Int(back) < real.count { focus = back }
            focusBeforePair = nil
            changed = true
        }
        let wanted = showGhosts && inBackup
        if wanted, let picture = real.withGhosts(movedNotes) {
            installTree(picture)
            bareTree = real
            changed = true
        } else if tree !== real {
            installTree(real)
            changed = true
        }
        guard changed else { return false }
        mapWork.nameCache = [:]
        treeVersion += 1
        if let tree { resolvePlanSynchronously(in: tree) }
        // The map in place of both disks is another picture. Moved files shown or hidden on the same map only change it.
        relayout(wasPair ? .replace : .recolor)
        // What a search found is numbered for the picture it was made in.
        if isSearching { runSearch() }
        return true
    }

    /// The folder you're in and the same folder on Backup's drive, as two halves. The drive is read in the background; the
    /// picture goes on screen when it's ready, if it's still wanted. One made ahead goes on screen at once.
    /// Says whether both disks are on screen now, a new picture: false when they already were, or are still being made.
    @discardableResult private func showPair(of real: DiskTree, on destination: BackupDestination, online: Bool, refreshed: Bool = false) -> Bool {
        guard let place = pairPlace(of: real, on: destination) else { return false }
        let notes = movedNotes, ghosts = showGhosts
        // Read again, what's on screen is what was there before.
        if !refreshed, let shown = pairWork.pairShown, tree === shown.picture.tree,
            shown.fits(real: real, place: place, online: online, ghosts: ghosts, notes: notes)
        {
            pairWork.pairTask?.cancel()
            return false
        }
        pairWork.pairTask?.cancel()
        if let ready = pairWork.readyPair, ready.fits(real: real, place: place, online: online, ghosts: ghosts, notes: notes) {
            pairWork.readyPairTask?.cancel()
            installPair(ready, refreshed: refreshed)
            if ScriptRunner.path != nil { print("both disks on screen at once") }
            return true
        }
        pairWork.readyPairTask?.cancel()
        pairWork.readyPair = nil
        let drive = destination.drive, source = sourceName
        let stop = LockedFlag()
        let asked = CACurrentMediaTime()
        pairWork.pairTask = Task { [weak self] in
            await withTaskCancellationHandler {
                let built = await Task.detached(priority: .userInitiated) {
                    let began = CACurrentMediaTime()
                    let made = PairPicture.build(
                        real: real, macFolder: place.folder, macPath: place.macPath, drivePath: place.drivePath, driveName: drive.name,
                        source: source,
                        notes: notes, ghosts: ghosts, online: online, listingDrive: drive, stop: stop)
                    if ScriptRunner.path != nil { print(String(format: "both disks built in %.0f ms", (CACurrentMediaTime() - began) * 1000)) }
                    return made
                }.value
                guard let self, let built, !Task.isCancelled, self.workTree === real, self.mode == .backup, self.view == .map || self.view == .copies,
                    self.showDriveSide, !self.isCleaning
                else { return }
                self.installPair(
                    ReadyPair(real: real, place: place, online: online, ghosts: ghosts, notes: notes, picture: built), refreshed: refreshed)
                // For a check: how long both disks took to be on screen after they were asked for.
                if ScriptRunner.path != nil { print(String(format: "both disks on screen after %.0f ms", (CACurrentMediaTime() - asked) * 1000)) }
            } onCancel: {
                stop.value = true
            }
        }
        return false
    }

    /// Which folder both disks are shown at, and where that is on each side: the folder you're in, or the top of the disk.
    private func pairPlace(of real: DiskTree, on destination: BackupDestination) -> PairPlaceOnDisks? {
        Self.pairPlace(of: real, at: focusBeforePair ?? focus, on: destination)
    }

    /// The same for a folder of that map, `realFocus`.
    private nonisolated static func pairPlace(of real: DiskTree, at realFocus: UInt32, on destination: BackupDestination) -> PairPlaceOnDisks? {
        var folder = realFocus
        // A group of macOS's own parts isn't a folder on the disk: its top stands for it.
        guard Int(folder) < real.count else { return nil }
        if folder != 0, real.nodes[Int(folder)].has(NodeFlag.synthetic), !real.nodes[Int(folder)].has(NodeFlag.anchor) { folder = 0 }
        // At the top, the whole disk beside the whole of this Mac's backup folder.
        guard let raw = folder == 0 ? (real.rootPath.isEmpty ? "/" : real.rootPath) : real.path(folder) else { return nil }
        let visible = PathMath.visible(raw)
        var drivePath = BackupPaths.onDrive(visible, under: destination.root)
        while drivePath.count > 1, drivePath.hasSuffix("/") { drivePath.removeLast() }
        return PairPlaceOnDisks(driveID: destination.drive.id, folder: folder, macPath: raw, drivePath: drivePath)
    }

    /// What it takes to make both disks for a new map off the main thread: the folder they're shown at, by its path, and the
    /// drive's half as it is now.
    struct PairOrder: Sendable {
        let keepPath: String?
        let destination: BackupDestination
        let online: Bool
        let ghosts: Bool
        let source: SourceName
        let notes: [MovedNote]
    }

    /// The order for a new map's pair while both disks are on screen; nil when they aren't.
    func pairOrder(for newTree: DiskTree) -> PairOrder? {
        guard mode == .backup, view == .map || view == .copies, showDriveSide, !isCleaning, let pair, pair.tree === tree,
            let bare = bareTree, bare.rootPath == newTree.rootPath, let destination = backup.destination
        else { return nil }
        let drive = connected(destination.drive)
        let realFocus = focusBeforePair ?? 0
        return PairOrder(
            keepPath: realFocus == 0 ? nil : bare.path(realFocus),
            destination: drive.map { BackupDestination(drive: $0, folder: destination.folder) } ?? destination, online: drive != nil,
            ghosts: showGhosts, source: sourceName, notes: movedNotes)
    }

    /// Both disks for a new map, as `showPair` makes them, at the same folder if it's still there.
    nonisolated static func makePair(_ order: PairOrder, of real: DiskTree) -> ReadyPair? {
        let focus = order.keepPath.flatMap { real.find(path: $0) } ?? 0
        guard let place = pairPlace(of: real, at: focus, on: order.destination) else { return nil }
        let drive = order.destination.drive
        guard
            let built = PairPicture.build(
                real: real, macFolder: place.folder, macPath: place.macPath, drivePath: place.drivePath, driveName: drive.name,
                source: order.source, notes: order.notes, ghosts: order.ghosts, online: order.online, listingDrive: drive,
                stop: LockedFlag())
        else { return nil }
        return ReadyPair(real: real, place: place, online: order.online, ghosts: order.ghosts, notes: order.notes, picture: built)
    }

    /// Both disks on screen, in place of the map. `refreshed`: made from the map just read again.
    private func installPair(_ ready: ReadyPair, refreshed: Bool = false) {
        let built = ready.picture
        // Both disks of the same folder, read again, glide to the new numbers. Any other pair is another picture.
        // By path: a folder's number in the map changes from one scan to the next.
        let glides =
            refreshed
            && pairWork.pairShown.map {
                $0.place.macPath == ready.place.macPath && $0.place.drivePath == ready.place.drivePath && $0.online == ready.online
            } == true
        if focusBeforePair == nil { focusBeforePair = focus }
        // What's picked on the drive stays picked: in this folder as it is now, or dropped if it's gone; elsewhere as it was.
        driveSelection = driveSelection.compactMap { file in
            guard file.path.hasPrefix(built.drivePath + "/") else { return file }
            return built.driveNode(path: file.path).flatMap { built.driveFile($0) }
        }
        installTree(built.tree, madeFrom: ready.real)
        bareTree = ready.real
        pair = built
        pairWork.pairShown = ready
        focus = 0
        selected = nil
        trail = []
        mapWork.nameCache = [:]
        treeVersion += 1
        resolvePlanSynchronously(in: built.tree)
        // Another picture: both disks in place of the map, or of another folder's pair.
        relayout(glides ? .settle : .replace)
        // Both disks of the folder you clicked: a search lists what's in it.
        if isSearching { runSearch() }
    }

    /// Both disks made a moment after the map or the folder you're in stops changing in Free Up, in the background, so
    /// they're ready when Backup is chosen.
    func prepareBothDisks() {
        guard mode == .freeUp, view == .map || view == .copies, showDriveSide, !isCleaning, let real = workTree, !real.isPartial,
            let destination = backup.destination, connected(destination.drive) == nil, !memoryWasShort
        else { return }
        if let ready = pairWork.readyPair, ready.real !== real { pairWork.readyPair = nil }
        guard let place = pairPlace(of: real, on: destination) else { return }
        let notes = movedNotes, ghosts = showGhosts
        if pairWork.readyPair?.fits(real: real, place: place, online: false, ghosts: ghosts, notes: notes) == true { return }
        pairWork.readyPairTask?.cancel()
        pairWork.readyPair = nil
        let drive = destination.drive, source = sourceName
        let stop = LockedFlag()
        pairWork.readyPairTask = Task { [weak self] in
            await withTaskCancellationHandler {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                let built = await Task.detached(priority: .utility) {
                    PairPicture.build(
                        real: real, macFolder: place.folder, macPath: place.macPath, drivePath: place.drivePath, driveName: drive.name,
                        source: source,
                        notes: notes, ghosts: ghosts, online: false, listingDrive: drive, stop: stop)
                }.value
                guard let self, let built, !Task.isCancelled, self.workTree === real else { return }
                self.pairWork.readyPair = ReadyPair(real: real, place: place, online: false, ghosts: ghosts, notes: notes, picture: built)
            } onCancel: {
                stop.value = true
            }
        }
    }

    /// Backup's picture going off screen is kept, made from what was read on the drive last, for when Backup comes back.
    private func keepPairShown() {
        if let shown = pairWork.pairShown, !shown.online, !memoryWasShort { pairWork.readyPair = shown }
        pairWork.pairShown = nil
    }

    /// The real map back on screen, before anything that changes it.
    func dropGhosts() {
        pairWork.pairTask?.cancel()
        if pair != nil { keepPairShown() }
        pair = nil
        guard let real = bareTree else { return }
        let wasPair = focusBeforePair != nil
        installTree(real)
        if wasPair {
            selected = nil
            trail = []
        }
        if let back = focusBeforePair, Int(back) < real.count { focus = back }
        focusBeforePair = nil
        mapWork.nameCache = [:]
        treeVersion += 1
        if let tree { resolvePlanSynchronously(in: tree) }
        if isSearching { runSearch() }
    }
}
