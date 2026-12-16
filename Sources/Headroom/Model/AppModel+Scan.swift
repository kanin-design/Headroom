import AppKit
import Observation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

/// A scan waiting to run, and how it was asked for.
struct ScanRequest {
    var hurry = false
    var readAll = false
}

/// Only the most recently requested complete map may replace the picture. A saved map and a fresh
/// scan of the same volume can finish out of order.
struct MapDelivery {
    private var generation: UInt64 = 0
    private(set) var isPending = false

    mutating func begin() -> UInt64 {
        generation &+= 1
        isPending = true
        return generation
    }

    mutating func accept(_ request: UInt64) -> Bool {
        guard isPending, generation == request else { return false }
        isPending = false
        return true
    }

    mutating func cancel() { isPending = false }
}

@MainActor
final class ScanSession {
    var scanGeneration = 0
    var didStart = false
    var activeScan: DiskScan?
    var heldPicture: DiskTree?
    var insightsRunning = false
    var insightsAt = Date.distantPast
    /// A scan held back while things leave the disk or come back to it: one a clean stopped, or one asked for meanwhile.
    var scanAfterClean: ScanRequest?
    /// When the first scan was started, for a script to say how long after the app started that was: a script's own first
    /// look comes later, once the window has been laid out.
    var firstScanBegan: Date?
    var delivery = MapDelivery()
    var otherDisk: Task<Void, Never>?
}

extension AppModel {
    // MARK: Starting

    func start() {
        guard !scanState.didStart else { return }
        scanState.didStart = true
        watchMemoryPressure()
        watchBackAndForwardKeys()
        watchSearchKeys()
        loadPlan()
        loadBackup()
        // Asking for each folder is gone: it brought up a prompt per folder, and still left the rest needing Full Disk Access.
        UserDefaults.standard.removeObject(forKey: "askPerFolder")
        // Asked while the window was being made, like the saved map below.
        hasFullAccess = LaunchReads.takeFullDiskAccess().map { !Self.actsLocked && $0 } ?? Self.mayReadEverything()
        volumes = VolumeFacts.available()
        volume = volumes.first
        guard let volume else { return }
        if !hasFullAccess, volume.isBoot, Self.guideAtLaunch {
            // Once the window is up, so the guide opens over the map.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.accessGuideRequests += 1 }
        }
        history = History.points(for: volume)
        let launch = DispatchTime.now()
        var saved: DiskTree?
        // Without Full Disk Access nothing is read, the saved map included: whatever it names would be looked at.
        let readAhead = LaunchReads.takeSavedMap(for: volume, rules: rules)
        if hasFullAccess, !CommandLine.arguments.contains("--no-cache"), let cached = readAhead ?? TreeCache.load(for: volume, rules: rules) {
            loadCatalogue(for: cached)
            present(cached, transition: .appear)
            cacheLoadMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - launch.uptimeNanoseconds) / 1e6
            watchJournal(from: cached, on: volume)
            saved = cached
        }
        restoreWindow()
        scan(refreshing: saved, accessKnown: true)
        readOtherDisksQuietly()
    }

    /// For a saved map: what changed while the app was closed is in the journal, unless so much has happened that reading
    /// the disk is quicker than going through it.
    private func watchJournal(from map: DiskTree, on facts: VolumeFacts) {
        guard facts.isBoot, let place = map.journal, let behind = ChangeJournal.distance(from: place, for: facts.mountPath),
            behind < 3_000_000
        else { return }
        journal?.stop()
        journal = ChangeJournal.Watcher(from: place, roots: ChangeJournal.roots(of: map))
    }

    /// The map a quiet scan can refresh, reading only what has changed since: one the startup disk's scan left whole, read
    /// in full within the last day, by this build and the same way, and that the journal has been watched from.
    private func refreshable(_ map: DiskTree?, facts: VolumeFacts, scan: DiskScan) -> DiskTree? {
        guard facts.isBoot, !HiddenNames.isOn, let map, map.isWhole, !map.isPartial, let place = map.journal,
            facts.owns(map), Date().timeIntervalSince(map.fullReadAt) < 86_400,
            map.readGuarded == scan.scanner.touchGuarded,
            let journal, journal.base == place, journal.roots == scan.watchRoots
        else { return nil }
        return map
    }

    /// Reads the disk. With no map on screen, you get a picture from the first frame that fills in as the scan goes, and it
    /// works like any other map. With a map on screen, the scan stays out of the way and the map glides to the new numbers
    /// at the end, and it only reads what has changed since that map, when it can. `hurry` is for when you asked: it runs at
    /// full power and reads everything, even if a quiet scan is already under way. `readAll` reads everything quietly.
    func scan(hurry: Bool = false, readAll: Bool = false, refreshing given: DiskTree? = nil, accessKnown: Bool = false) {
        if isScanning {
            if hurry {
                scanIsHurrying = true
                scanState.activeScan?.scanner.setHurry(true)
            }
            return
        }
        // Nothing replaces the map while things are leaving it, so the scan waits until they've gone.
        if isCleaning {
            scanOnceCleaned(hurry: hurry, readAll: readAll)
            return
        }
        guard let volume else { return }
        guard let facts = VolumeFacts.read(path: volume.mountPath) else { return }
        guard facts.isSameVolume(as: volume) else {
            switchVolume(facts)
            return
        }
        self.volume = facts
        // At launch it was asked a moment ago, and asking takes 5 ms.
        if !accessKnown { hasFullAccess = Self.mayReadEverything() }
        guard hasFullAccess else {
            showWithoutAccess(facts)
            // Asking to read the disk again, with nothing allowed to be read, brings up the way to allow it.
            if hurry { accessGuideRequests += 1 }
            return
        }
        let scan = DiskScan(facts: facts, rules: rules, fullAccess: hasFullAccess)
        scanState.activeScan = scan
        isScanning = true
        if scanState.firstScanBegan == nil { scanState.firstScanBegan = Date() }
        scanIsHurrying = hurry
        scanFiles = 0
        scanState.scanGeneration += 1
        scanState.heldPicture = nil
        let generation = scanState.scanGeneration
        let showPictures = (tree == nil || tree?.isPartial == true) && mapsOnTheirWay == 0
        let mode: ScanMode = hurry ? .full : (showPictures ? .firstLook : .quiet)
        // Free space, macOS and swap come straight from the disk, so the very first frame already has them.
        if showPictures { show(scan.picture()) }
        let map = hurry || readAll ? nil : refreshable(given ?? tree, facts: facts, scan: scan)
        // The small files are refreshed with the map, from the catalogue written for it. With none, everything is read,
        // so the new one is whole.
        let writesCatalogue = searchesSmallFiles
        let catalogueGeneration = SmallFiles.generation
        let catalogueBase = writesCatalogue ? map.flatMap { catalogue(for: $0) ?? SmallFileCatalogue.load(volume: facts.name, for: $0) } : nil
        let base = writesCatalogue && catalogueBase == nil ? nil : map
        if base == nil, facts.isBoot {
            // Everything's read, and the journal is watched from here, for the refresh after.
            journal?.stop()
            journal = ChangeJournal.Watcher.starting(roots: scan.watchRoots)
            scan.place = journal?.base
        }
        let journal = base == nil ? nil : self.journal

        Thread.detachNewThread { [weak self] in
            Thread.current.qualityOfService = .userInitiated
            var note = "read everything"
            var refreshed = false
            if let base, let journal {
                // At launch, what happened while the app was closed comes first.
                let asked = Date()
                if let place = base.journal, journal.waitForHistory(timeout: 6), let taken = journal.take(from: place) {
                    if scan.refresh(from: base, changes: taken.changes, place: taken.next) {
                        refreshed = true
                        note = String(
                            format: "refreshed: %.2f s for the journal, %d folders changed, %d of the map's read again",
                            Date().timeIntervalSince(asked), taken.changes.folders.count, scan.foldersToRead)
                    } else {
                        scan.place = taken.next
                    }
                } else {
                    let fresh = ChangeJournal.Watcher.starting(roots: scan.watchRoots)
                    scan.place = fresh?.base
                    DispatchQueue.main.async {
                        guard let self, self.scanState.scanGeneration == generation else { fresh?.stop(); return }
                        self.journal?.stop()
                        self.journal = fresh
                    }
                }
            }
            let writer =
                writesCatalogue
                ? SmallFileWriter(
                    volume: facts.name, volumeID: facts.id, refreshing: refreshed ? catalogueBase : nil, generation: catalogueGeneration)
                : nil
            scan.scanner.smallFiles = writer
            // A picture is a copy of the whole tree, so there's never a second one waiting behind one nobody has looked at yet.
            let pictureWaiting = LockedFlag()
            let windowHidden = self?.windowHidden
            scan.run(
                mode: mode,
                tick: {
                    let files = Int(scan.scanner.filesSoFar)
                    let picture = showPictures && !pictureWaiting.value && windowHidden?.value != true ? scan.picture() : nil
                    if picture != nil { pictureWaiting.value = true }
                    DispatchQueue.main.async {
                        if picture != nil { pictureWaiting.value = false }
                        guard let self, self.scanState.scanGeneration == generation else { return }
                        self.scanFiles = files
                        if let picture { self.show(picture) }
                    }
                })
            if scan.surprised {
                writer?.abandon()
                DispatchQueue.main.async {
                    guard let self, self.scanState.scanGeneration == generation else { return }
                    // Read again in full, and still at full power if you were waiting for it.
                    let hurried = self.scanIsHurrying
                    self.stopScan()
                    self.scan(hurry: hurried, readAll: true)
                }
                return
            }
            let tree = scan.tree
            // A scan that was stopped, or a disk that was unplugged halfway, has only part of the picture. Keeping it
            // would show the wrong map on the next launch and spoil the next comparison.
            let complete = !scan.scanner.wasCancelled && facts.isStillMounted
            let snapshot = complete ? History.record(tree: tree, facts: facts) : []
            let catalogue = complete ? writer?.finish(tree) : nil
            writer?.abandon()
            if complete {
                TreeCache.save(tree, for: facts, rules: scan.rules)
                DiskIndex.save(tree)
            }
            DispatchQueue.main.async {
                guard let self, self.scanState.scanGeneration == generation else { return }
                guard complete else {
                    self.stopScan()
                    self.volumesChanged()
                    return
                }
                self.isScanning = false
                self.scanIsHurrying = false
                self.scanState.heldPicture = nil
                self.lastScanNote = note
                self.scanFiles = Int(tree.totalFiles[0])
                self.scanState.activeScan = nil
                self.history = snapshot
                if let catalogue, self.searchesSmallFiles, catalogueGeneration == SmallFiles.generation { self.keep(catalogue) }
                // The same disk read again: each piece glides to its new size, as after a clean.
                self.present(tree, transition: .settle)
            }
        }
    }

    /// Without Full Disk Access, Headroom reads nothing at all, so macOS never has a folder to ask you about. The ring shows
    /// what the disk itself reports: free space, macOS's own volumes, and the rest in one piece, waiting for access.
    private func showWithoutAccess(_ facts: VolumeFacts) {
        scanState.otherDisk?.cancel()
        journal?.stop()
        journal = nil
        let waiting = DiskScan(facts: facts, rules: rules, fullAccess: false).picture()
        waiting.displayNames[waiting.hidden] = UIText.RingNames.waitingForAccess
        scanFiles = 0
        // A map read before access went is put away too, so nothing on it gets looked at.
        discardMap()
        show(waiting)
    }

    /// One more step of the scan that's running. Whatever you're doing carries on, and the numbers only get fuller.
    func show(_ picture: DiskTree) {
        if HiddenNames.isOn {
            HiddenNames.apply(to: picture)
            mapWork.nameCache = [:]
        }
        guard let current = tree else {
            installTree(picture)
            mapWork.nameCache = [:]
            treeVersion += 1
            resolvePlanSynchronously(in: picture)
            relayout(.appear)
            if isSearching { runSearch() }
            workOutInsights(from: picture)
            // A saved map is whole at once, so Copies, if that's the view you left, can look straight away.
            if view == .copies { refreshCopies() }
            return
        }
        guard current.isPartial else { return }
        // A zoom is under way. New numbers wait a moment, so they don't bend its path.
        let sinceZoom = Date().timeIntervalSince(mapWork.zoomedAt)
        if sinceZoom < 0.5 {
            let alreadyWaiting = scanState.heldPicture != nil
            scanState.heldPicture = picture
            if !alreadyWaiting {
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(0.5 - sinceZoom))
                    guard let self, let held = self.scanState.heldPicture else { return }
                    self.scanState.heldPicture = nil
                    self.show(held)
                }
            }
            return
        }
        let restarted = current.scanID != picture.scanID
        if restarted {
            // The scan started over, so its folders have new numbers, and nothing that holds the old ones can stay.
            focus = 0
            trail = []
            selected = nil
            forgetOpenedRow()
            resetVisits()
            mapWork.nameCache = [:]
            suggestions = Suggestions()
            boxes = []
            winsScanID = nil
            rowOfNode = [:]
            shownRows = []
            otherCopies = [:]
            changes = nil
            changesScanID = nil
            reclaim = nil
            changeRows = []
            changeShrank = []
            stopCopies()
            copies = nil
            copyGroupsHere = []
        }
        installTree(picture)
        treeVersion += 1
        if !plan.isEmpty { resolvePlanSynchronously(in: picture) }
        refreshLive()
        if restarted, isSearching { runSearch() }
        workOutInsights(from: picture)
    }

    /// New numbers for the picture you're already looking at. Whatever is lit is looked up again, under the pointer or from
    /// a row in the panel, and says its new numbers.
    private func refreshLive() {
        // The same spring as the ring's, so names stay with their pieces.
        Motion.animate(.spring(response: 0.81, dampingFraction: 1)) { refreshRing(.live, repoint: true) }
    }

    /// Free Up and Changes during a scan: off the main thread and low priority, every couple of seconds.
    private func workOutInsights(from picture: DiskTree) {
        guard !scanState.insightsRunning, Date().timeIntervalSince(scanState.insightsAt) >= 2 else { return }
        scanState.insightsRunning = true
        let input = insightInputs
        Task.detached(priority: .utility) {
            let worked = Self.workOut(picture, from: input)
            await MainActor.run {
                self.scanState.insightsRunning = false
                self.scanState.insightsAt = Date()
                guard self.tree?.isPartial == true, self.tree?.scanID == picture.scanID else { return }
                self.adopt(worked)
                if self.isSearching { self.runSearch() }
                if self.view != .map { self.refreshLive() }
            }
        }
    }

    /// With the window out of sight, nothing is drawn, and a running scan makes no pictures for it.
    func windowCameOrWent(isVisible: Bool) {
        windowHidden.value = !isVisible
        if isVisible { scanState.activeScan?.tickSoon() }
    }

    /// While a scan is showing its progress, what you're looking at is read first.
    func readFocusFirst() {
        guard let scan = scanState.activeScan, let tree, tree.isPartial, tree.scanID == scan.tree.scanID else { return }
        let folder: UInt32? = focus == 0 ? nil : focus
        DispatchQueue.global(qos: .userInitiated).async {
            scan.scanner.prioritize(folder)
            scan.tickSoon()
        }
    }

    /// Stops a running scan and starts again. One you were waiting for stays one you're waiting for.
    func restartScan(hurry: Bool = false) {
        let hurried = scanIsHurrying
        stopScan()
        scan(hurry: hurry || hurried)
    }

    /// Ends the scan that's running, if there is one. Nothing it still sends is shown, not even its last picture, and it's
    /// no longer one you're waiting for.
    func stopScan() {
        scanState.activeScan?.scanner.cancel()
        scanState.activeScan = nil
        isScanning = false
        scanIsHurrying = false
        scanState.heldPicture = nil
        scanState.scanGeneration &+= 1
    }

    /// A scan for when the things leaving the disk have gone. Asked for more than once, it does the most that was asked.
    func scanOnceCleaned(hurry: Bool = false, readAll: Bool = false) {
        let wanted = scanState.scanAfterClean ?? ScanRequest()
        scanState.scanAfterClean = ScanRequest(hurry: wanted.hurry || hurry, readAll: wanted.readAll || readAll)
    }

    /// They've gone, so the scan that was waiting runs now.
    func runScanAfterClean() {
        guard let wanted = scanState.scanAfterClean else { return }
        scanState.scanAfterClean = nil
        scan(hurry: wanted.hurry, readAll: wanted.readAll)
    }

    /// Shows a new tree. What the views ask of it is worked out first, so the tree and everything derived from it
    /// change in one step and nothing ever reads one tree with another tree's numbers.
    private func present(_ newTree: DiskTree, transition: RingTransition) {
        if HiddenNames.isOn { HiddenNames.apply(to: newTree) }
        let input = insightInputs
        let edits = mapEdits
        // In Backup with both disks on screen, the new map's pair is made along with it, so the ring changes once.
        let pairOrder = pairOrder(for: newTree)
        let request = scanState.delivery.begin()
        Task.detached(priority: .userInitiated) {
            let worked = Self.workOut(newTree, from: input)
            let madePair = pairOrder.flatMap { Self.makePair($0, of: newTree) }
            await MainActor.run {
                // You may have picked another disk while this was being worked out.
                guard self.scanState.delivery.accept(request), self.hasFullAccess, let volume = self.volume,
                    volume.owns(newTree)
                else { return }
                // Things left this disk, or came back, after this map was read: it would show them where they no longer
                // are. The map on screen stays, and the disk is read again once they've gone.
                if Self.isOutOfDate(replacing: self.tree, with: newTree, cleaning: self.isCleaning, editsThen: edits, editsNow: self.mapEdits) {
                    self.scanOnceCleaned()
                    if !self.isCleaning { self.runScanAfterClean() }
                    return
                }
                // The end of a scan you've been watching: its folders are the same ones, so you simply stay where you are.
                let sameScan = self.tree?.scanID == newTree.scanID
                var newFocus: UInt32?
                // A search kept to a folder, while the ring shows a file it found, keeps to it on the new map, by its path.
                let keepsSearch = self.searchKeptTo != nil
                let keptSearchPath = self.searchKeptTo.flatMap { $0 == 0 ? nil : self.tree?.path($0) }
                if !sameScan {
                    self.pointedThing = nil
                    self.closeLook()
                    self.carryVisits(to: newTree)
                    // Keep your place, if the folder you were looking at still exists.
                    var keepPath: String?
                    // With both sides on screen, the place is the real map's folder they were drawn for.
                    let showingPair = self.pair != nil && self.pair?.tree === self.tree
                    let realFocus = showingPair ? (self.focusBeforePair ?? 0) : self.focus
                    if realFocus != 0, let tree = showingPair ? self.bareTree : self.tree { keepPath = tree.path(realFocus) }
                    newFocus = keepPath.flatMap { newTree.find(path: $0) } ?? 0
                    self.trail = []
                    self.selected = nil
                    self.forgetOpenedRow()
                }
                self.installTree(newTree)
                self.mapWork.nameCache = [:]
                self.treeVersion += 1
                // Moved files, or both sides, are drawn again from the new map, once it's on screen: at once if its pair was made.
                self.pairWork.cancelPending()
                self.pair = nil
                self.focusBeforePair = nil
                if let madePair, !sameScan { self.pairWork.readyPair = madePair }
                if (self.showGhosts || self.showDriveSide) && (madePair == nil || sameScan) { DispatchQueue.main.async { self.applyGhosts() } }
                // Only now, so what moving there sets off reads the new tree with the new tree's numbers.
                self.showingFind = keepsSearch
                if let newFocus { self.focus = newFocus }
                self.showingFind = false
                if keepsSearch, !sameScan { self.searchKeptTo = keptSearchPath.map { newTree.find(path: $0) ?? 0 } ?? 0 }
                self.resolvePlanSynchronously(in: newTree)
                self.adopt(worked)
                // Copies looks again whenever there's a new map of the whole disk, remembering what hasn't changed.
                if self.view == .copies { self.refreshCopies() }
                // What was read for a saved map is read again once the scan after it has finished.
                var isFresh = true
                if case .appear = transition { isFresh = false }
                self.gatherFacts(for: newTree, afresh: isFresh)
                if sameScan {
                    self.refreshLive()
                    self.refreshStory()
                } else if madePair == nil || !self.applyGhosts(refreshed: true) {
                    self.relayout(transition)
                }
                // What a search found is numbered in the tree it was made from, and a scan you watched ends with folders
                // it hadn't read when you typed.
                if self.isSearching { self.runSearch() }
            }
        }
    }

    /// Whether a map that has just arrived was read before the one on screen, of the same disk, was changed by hand.
    nonisolated static func isOutOfDate(replacing shown: DiskTree?, with new: DiskTree, cleaning: Bool, editsThen: Int, editsNow: Int) -> Bool {
        guard let shown, !shown.isPartial, shown.rootPath == new.rootPath else { return false }
        return cleaning || editsThen != editsNow
    }

    /// A new tree numbers its folders afresh, so the row that was open, and the folders remembered for it, mean nothing in it.
    private func forgetOpenedRow() {
        expandedRow = nil
        expandedFocus = nil
        focusBeforeExpanding = nil
    }

    /// The disk is gone or no longer readable. Don't let a pending task repopulate the old disk's UI.
    func discardMap() {
        scanState.delivery.cancel()
        pairWork.discard()
        pair = nil
        bareTree = nil
        focusBeforePair = nil
        closeLook()
        pointedThing = nil
        pointingTask?.cancel()
        pointing = nil
        mapWork.nameCache = [:]
        catalogues = []
        searchKeptTo = nil
        scanState.heldPicture = nil
        if tree == nil { resetSearch() }
        installTree(nil)
        // The plan's node numbers belong to the disk that was on screen, and so does everything worked out from them.
        planPlaces = PlanPlaces()
        planNumbers.after = nil
        facts = .none
        factsOfSavedMap = false
        rowOfNode = [:]
        winsScanID = nil
        otherCopies = [:]
        takenOut = []
        forgetOpenedRow()
        focus = 0
        trail = []
        selected = nil
        resetVisits()
        suggestions = Suggestions()
        boxes = []
        shownRows = []
        changeRows = []
        changeShrank = []
        changes = nil
        changesScanID = nil
        reclaim = nil
        // Nothing of the last disk's is drawn, pointed at or lit: its node numbers mean other things.
        chart.show(.empty)
    }

    func switchVolume(_ facts: VolumeFacts) {
        if let volume, facts.isSameVolume(as: volume) { return }
        stopScan()
        discardMap()
        volume = facts
        history = History.points(for: facts)
        let cached = hasFullAccess ? TreeCache.load(for: facts, rules: rules) : nil
        if let cached {
            loadCatalogue(for: cached)
            present(cached, transition: .appear)
        }
        scan(refreshing: cached)
    }

    /// A disk was plugged in or removed. If it was the one on screen, go back to the startup disk.
    func volumesChanged() {
        volumes = VolumeFacts.available()
        refreshDrives()
        // Backup's drive plugged in or out: its half is read again, or drawn from what was read there last.
        if showDriveSide, mode == .backup, let pair, pair.online != (backup.destination.flatMap { connected($0.drive) } != nil) { applyGhosts() }
        readOtherDisksQuietly()
        guard let volume, !volumes.contains(where: { $0.isSameVolume(as: volume) }), let boot = volumes.first else { return }
        switchVolume(boot)
    }

    /// The app came to the front again. If a while has passed, or the Trash may have been emptied, refresh quietly.
    func didBecomeActive() {
        guard scanState.didStart, let tree else { return }
        // Coming back from System Settings with Full Disk Access switched on: read the rest straight away.
        let access = Self.mayReadEverything()
        if access != hasFullAccess {
            hasFullAccess = access
            restartScan(hurry: true)
            return
        }
        dropGoneFromBackup()
        guard !isScanning else { return }
        let age = Date().timeIntervalSince(tree.finishedAt)
        if age > 900 || rescanWhenBack {
            rescanWhenBack = false
            scan()
        }
        if mode == .freeUp, !plan.isEmpty { runChecks(fresh: true) }
    }
}
