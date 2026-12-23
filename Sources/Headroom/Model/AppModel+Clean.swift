import AppKit

struct CleanProgress: Equatable {
    var done: Int
    var total: Int
    var title: String
    var bytesDone: UInt64 = 0
    var bytesTotal: UInt64 = 0
}

/// What's left to do after a clean: everything is in the Trash, and it can still come back.
struct AfterClean: Equatable {
    enum State: Equatable {
        case waiting
        case emptying
        case done(got: UInt64)
    }

    var things: [CleanedThing]
    /// What emptying gives back.
    var bytes: UInt64
    var includesOldTrash: Bool
    var oldTrashBytes: UInt64 = 0
    /// What was already in the Trash when you said that can go too. Anything thrown away since then stays.
    var oldTrashItems: [String] = []
    /// Which file each of those was then, so something else that has taken its name since isn't mistaken for it.
    var oldTrashIDs: [String: String] = [:]
    var failed = 0
    var heldBack = 0
    /// What couldn't be deleted when it came to it.
    var notDeleted = 0
    var state: State = .waiting
    var isEmptying: Bool { state == .emptying }

    /// Whether what a move to a drive sent to the Trash is part of this.
    @MainActor
    func holds(_ job: DriveJob) -> Bool {
        guard job.kind == .move else { return false }
        let moved = Set(job.entries.map { PlanItem.id(movedToDrive: $0.id) })
        return things.contains { moved.contains($0.itemID) }
    }
}

/// Everything that takes things off the disk or brings them back: a clean, a Send to Trash, taking out copies, Undo,
/// and emptying the Trash. The map is only ever changed through `draftTree` and `showDraft`.
extension AppModel {
    // MARK: Clean

    /// Checks everything one last time, then carries out what's ready. What isn't ready stays planned.
    func cleanNow() {
        guard !isCleaning, let tree, !tree.isPartial else { return }
        let items = plan.items
        let bytes = planNumbers.byItem
        let apps = runningApps()
        let tops = planPlaces.nodes.values.flatMap { $0 }
        let excluded = planPlaces.excluded
        let others = otherCopies.mapValues { (title: $0.title, bytes: $0.bytes) }
        let fullAccess = hasFullAccess
        let failedBefore = cleanFailures
        let stop = beginRemoval(CleanProgress(done: 0, total: 0, title: UIText.Inspector.FreeUp.checking))

        Task.detached(priority: .userInitiated) {
            let result = Self.adding(
                failedBefore,
                to: PlanChecks.run(items: items, trueBytes: bytes, otherCopy: others, runningApps: apps, fullAccess: fullAccess, thorough: true))
            let effect = Accounting.effect(of: tops, except: excluded, in: tree)
            let fm = FileManager.default
            var work: [(item: PlanItem, paths: [String])] = []
            var goneIDs: [String] = []
            var oldTrashItems: [String] = []
            var oldTrashBytes: UInt64 = 0
            for item in items {
                guard let check = result[item.id] else { continue }
                if check.isGone { goneIDs.append(item.id) }
                guard check.canGo else { continue }
                if item.isEmptyTrash {
                    // Exactly what's in there now, before anything joins it.
                    if let folder = item.paths.first { oldTrashItems += Cleaner.trashContents(folder) }
                    oldTrashBytes &+= bytes[item.id] ?? item.lastKnownBytes
                    continue
                }
                let paths = PlanList.effectivePaths(of: item) { (try? fm.contentsOfDirectory(atPath: $0)) ?? [] }
                let going = paths.filter { path in
                    fm.fileExists(atPath: path) && !check.heldPaths.contains { PathMath.isInside(path, $0) || PathMath.isInside($0, path) }
                }
                if !going.isEmpty { work.append((item, going)) }
            }
            let total = work.reduce(0) { $0 + $1.paths.count }
            let oldItems = oldTrashItems
            let oldBytes = oldTrashBytes
            let gone = goneIDs
            await MainActor.run {
                self.checks = result
                self.cleanProgress = CleanProgress(done: 0, total: total, title: UIText.Inspector.FreeUp.starting)
            }
            var failedPaths: [String: [String]] = [:]
            var reasons: [String: CheckProblem] = [:]
            var done = 0
            for (item, paths) in work {
                if stop.value { break }
                for path in paths {
                    if stop.value { break }
                    var moved: (place: String, identity: String?)?
                    do {
                        if case .move(let folder) = item.step {
                            let name = (path as NSString).lastPathComponent
                            let soFar = done
                            // Every few megabytes copied says so. The window hears of it ten times a second.
                            let pace = Pace()
                            try Cleaner.copyAndVerify(path, into: PlanList.moveDestination(of: path, item: item, folder: folder), stop: stop) {
                                progress in
                                guard pace.isDue() else { return }
                                let update = CleanProgress(
                                    done: soFar, total: total, title: UIText.Inspector.FreeUp.copying(name), bytesDone: progress.bytesDone,
                                    bytesTotal: progress.bytesTotal)
                                Task { @MainActor in if self.cleanProgress != nil { self.cleanProgress = update } }
                            }
                        }
                        if let kept = item.keptCopy, item.step == .trash {
                            // A duplicate ticked in Copies: read against the copy you keep first, as Delete there does.
                            moved = try Cleaner.replaceCopy(path, of: kept, with: .nothing, stop: stop)
                        } else {
                            moved = try Cleaner.trash(path, step: item.step, stop: stop)
                        }
                    } catch {
                        failedPaths[item.id, default: []].append(path)
                        reasons[item.id] = Cleaner.whyItFailed(error)
                    }
                    done += 1
                    let count = done
                    let inTrash = moved
                    let share = effect.perTop
                    await MainActor.run {
                        self.cleanProgress = CleanProgress(done: count, total: total, title: item.title)
                        if let inTrash { self.didMove(path, to: inTrash.place, identity: inTrash.identity, item: item, trueBytes: share, tree: tree) }
                    }
                    // If an app itself won't go, its settings and caches stay with it.
                    if item.step == .uninstall, inTrash == nil, path == paths.first { break }
                }
            }
            let failures = failedPaths
            let reasonsNow = reasons
            let workDone = work
            await MainActor.run {
                self.cleanFailures.merge(reasonsNow) { $1 }
                self.finishClean(
                    work: workDone, goneIDs: gone, failed: failures, oldTrashItems: oldItems, oldTrashBytes: oldBytes, tree: tree)
            }
        }
    }

    func stopCleaning() { cleanStop.value = true }

    /// A quit that was waiting for what has just stopped goes on now. True when there was one.
    func quitIfWaiting() -> Bool {
        guard quitAfterClean else { return false }
        cleanStoppedForQuit = true
        quitWhenNothingIsLeft()
        return true
    }

    /// A quit that had to wait goes on once nothing is left to wait for: a clean stopped at a safe point, and a new version in
    /// place. Either can end first. What the plan got to is written down last thing.
    func quitWhenNothingIsLeft() {
        guard !Updater.shared.isInstalling, !quitAfterClean || cleanStoppedForQuit else { return }
        savePlan()
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    // MARK: Send to Trash

    /// One thing, right away, without going through the list. It has the same checks and the same way back as a clean. What
    /// you'd get back was said in the menu, so a hard link is no reason to stop here.
    func sendToTrash(_ thing: NamedThing, anyway: Bool = false) {
        guard let node = thing.single, node != 0, let tree, mayEditPlan() else { return }
        guard !tree.isPartial else {
            showTip(UIText.Messages.stillScanning)
            return
        }
        let title = displayName(node)
        guard let path = planPath(node, in: tree), let raw = tree.path(node), Safety.canTrash(raw) else {
            showTip(UIText.Messages.isProtected(title))
            return
        }
        let item = PlanItem(
            id: PlanItem.id(sent: path), title: title, note: tree.friendlyPath(node), tierRaw: Tier.noLoss.rawValue, paths: [path],
            lastKnownBytes: tree.totals[Int(node)], acceptedInUseAt: anyway ? Date() : nil, diskID: Cleaner.diskID(of: path))
        let apps = runningApps()
        let fullAccess = hasFullAccess
        let stop = beginRemoval(CleanProgress(done: 0, total: 1, title: title))
        Task.detached(priority: .userInitiated) {
            let check =
                PlanChecks.run(items: [item], trueBytes: [:], otherCopy: [:], runningApps: apps, fullAccess: fullAccess)[item.id] ?? ItemCheck()
            let share = Accounting.effect(of: [node], except: [], in: tree).perTop
            var reason = check.canGo ? nil : check.problems.first { $0.holdsBack || $0 == .gone }
            var moved: (place: String, identity: String?)?
            if reason == nil {
                do { moved = try Cleaner.trash(path, stop: stop) } catch { reason = Cleaner.whyItFailed(error) }
            }
            let inTrash = moved
            let why = reason
            await MainActor.run {
                // Something using it is yours to overrule, so you're asked, instead of it quietly staying where it is.
                if case .inUse? = why, let raw = tree.path(node) { self.busyToSend = BusyThing(path: raw, title: title, why: why?.text ?? "") }
                self.finishSending(node, item, path: path, moved: inTrash, why: why, share: share, tree: tree)
            }
        }
    }

    // MARK: Taking out copies

    /// What becomes of the copies of a set that aren't kept.
    enum CopyAction: String, CaseIterable {
        case delete, hardlink, symlink

        var title: String {
            switch self {
            case .delete: UIText.Inspector.Copies.delete
            case .hardlink: UIText.Inspector.Copies.hardlink
            case .symlink: UIText.Inspector.Copies.symlink
            }
        }

        fileprivate var replacement: Cleaner.Replacement {
            switch self {
            case .delete: .nothing
            case .hardlink: .hardlink
            case .symlink: .symlink
            }
        }
    }

    /// Deletes the copies of a set that aren't kept, or replaces them with hard links or symlinks to the ones that are. Each
    /// copy is checked as anything cleaned is, read through against the copy kept, and goes to the Trash on record, so Undo
    /// puts it back as it was.
    func takeCopies(_ group: CopyGroup, _ action: CopyAction) {
        guard group.kind == .duplicate, let tree, mayEditPlan(), !isCleaning else { return }
        guard !tree.isPartial else {
            showTip(UIText.Messages.stillScanning)
            return
        }
        var pairs: [(node: UInt32, path: String, kept: String, item: PlanItem)] = []
        // Each copy to the kept copy of its own file.
        for (keeper, extra) in group.sets.flatMap({ set in set.extras.map { (set.keeper, $0) } }) {
            // The copy you keep by the path you see: a symlink made to it should read like one you'd make yourself, not
            // point through the data volume.
            guard let path = planPath(extra, in: tree), let raw = tree.path(extra), Safety.canTrash(raw),
                let kept = tree.path(keeper).map(PathMath.visible)
            else { continue }
            let note =
                switch action {
                case .delete: UIText.Shared.duplicateOf(tree.friendlyPath(keeper))
                case .hardlink: UIText.Inspector.FreeUp.hardlinkTo(tree.friendlyPath(keeper))
                case .symlink: UIText.Inspector.FreeUp.symlinkTo(tree.friendlyPath(keeper))
                }
            pairs.append(
                (
                    extra, path, kept,
                    PlanItem(
                        id: action.rawValue + ":" + path, title: tree.name(extra), note: note,
                        tierRaw: (action == .delete ? Tier.yourCall : Tier.noLoss).rawValue, paths: [path],
                        lastKnownBytes: tree.totals[Int(extra)], diskID: Cleaner.diskID(of: path))
                ))
        }
        guard !pairs.isEmpty else {
            showTip(UIText.Messages.theseFilesAreProtected)
            return
        }
        let apps = runningApps()
        let fullAccess = hasFullAccess
        let stop = beginRemoval(CleanProgress(done: 0, total: pairs.count, title: group.title))
        let title = group.title
        Task.detached(priority: .userInitiated) {
            var linked: [TakenCopy] = []
            var why: CheckProblem?
            // All of them are checked at once, as before a clean, and the ones left again once that's a minute old: reading
            // big files takes a while, and one may have been opened meanwhile.
            var checks: [String: ItemCheck] = [:]
            var checkedAt = Date.distantPast
            for (at, pair) in pairs.enumerated() {
                if stop.value { break }
                if Date().timeIntervalSince(checkedAt) > OpenFiles.goodFor {
                    checks = PlanChecks.run(
                        items: pairs[at...].map(\.item), trueBytes: [:], otherCopy: [:], runningApps: apps, fullAccess: fullAccess)
                    checkedAt = Date()
                }
                let check = checks[pair.item.id] ?? ItemCheck()
                if !check.canGo, let problem = check.problems.first(where: { $0.holdsBack || $0 == .gone }) {
                    why = problem
                    continue
                }
                do {
                    let moved = try Cleaner.replaceCopy(pair.path, of: pair.kept, with: action.replacement, stop: stop)
                    linked.append(
                        TakenCopy(
                            node: pair.node, path: pair.path, item: pair.item, place: moved.place, identity: moved.identity,
                            linkedTo: action == .delete ? nil : pair.kept))
                } catch Cleaner.Failure.linkFailed(let left?) {
                    // In the Trash with nothing in its place: on record as that, so Undo brings it back.
                    linked.append(
                        TakenCopy(node: pair.node, path: pair.path, item: pair.item, place: left.place, identity: left.identity, linkedTo: nil))
                    why = Cleaner.whyItFailed(Cleaner.Failure.linkFailed(leftInTrash: left))
                } catch {
                    why = Cleaner.whyItFailed(error)
                }
                let done = at + 1
                await MainActor.run { self.cleanProgress?.done = done }
            }
            let share = Accounting.effect(of: linked.map(\.node), except: [], in: tree).perTop
            let finished = linked, problem = why
            await MainActor.run { self.finishTaking(finished, action, why: problem, share: share, tree: tree, title: title) }
        }
    }

    /// A copy that went to the Trash, and the path a link to took its place, if one did.
    private struct TakenCopy: Sendable {
        var node: UInt32
        var path: String
        var item: PlanItem
        var place: String
        var identity: String?
        var linkedTo: String?
    }

    private func finishTaking(_ linked: [TakenCopy], _ action: CopyAction, why: CheckProblem?, share: [UInt32: UInt64], tree: DiskTree, title: String)
    {
        cleanProgress = nil
        if linked.isEmpty {
            showTip([UIText.Messages.nothingChanged, why?.text].compactMap { $0 }.joined(separator: " "), for: 6)
        } else {
            for l in linked {
                didMove(l.path, to: l.place, identity: l.identity, item: l.item, trueBytes: share, tree: tree, linkedTo: l.linkedTo)
            }
            putOnRecord(takePending())
            for l in linked where plan.covers(l.path) { plan.takeBack(l.path) }
            rescanWhenBack = true
            refreshShownRows()
            showWhatLeft(of: tree)
            let done =
                switch action {
                case .delete: UIText.Messages.movedCopies(linked.count, of: title)
                case .hardlink: UIText.Messages.hardlinkedCopies(linked.count, of: title)
                case .symlink: UIText.Messages.symlinkedCopies(linked.count, of: title)
                }
            let left = why.map { UIText.Messages.skippedSome($0.text) }
            showTip([done, left].compactMap { $0 }.joined(separator: " "), for: 8, offeringUndo: true)
        }
        endRemoval()
    }

    /// You were told what's using it, and it goes anyway. The map may have been read again while you were deciding.
    func sendAnyway(_ busy: BusyThing) {
        guard let tree, let node = tree.find(path: busy.path) else {
            showTip(UIText.Messages.noLongerThere(busy.title))
            return
        }
        sendToTrash(NamedThing(node), anyway: true)
    }

    private func finishSending(
        _ node: UInt32, _ item: PlanItem, path: String, moved: (place: String, identity: String?)?, why: CheckProblem?, share: [UInt32: UInt64],
        tree: DiskTree
    ) {
        cleanProgress = nil
        if let moved {
            // The card moves on to what's next, so that you can go through a whole row of things.
            let looking = look?.node == node ? look : nil
            let next = looking == nil ? nil : LookContents.next(after: node, in: tree, by: sortBy)
            didMove(path, to: moved.place, identity: moved.identity, item: item, trueBytes: share, tree: tree)
            putOnRecord(takePending())
            if plan.covers(path) { plan.takeBack(path) }
            rescanWhenBack = true
            refreshShownRows()
            showWhatLeft(of: tree)
            let there = (moved.place as NSString).lastPathComponent
            showTip(
                UIText.Messages.movedToTrash(item.title, renamed: there == (path as NSString).lastPathComponent ? nil : there), for: 8,
                offeringUndo: true)
            if let looking {
                if let next {
                    if look == nil { openLook(next, onLeft: looking.onLeft) } else { showInLook(next, steppingIn: false) }
                } else {
                    closeLook()
                }
            }
        } else if busyToSend == nil {
            showTip([UIText.Messages.wasntMoved(item.title), why?.text].compactMap { $0 }.joined(separator: " "), for: 6)
        }
        endRemoval()
    }

    /// The Undo button under the ring, and ⌘Z. While you're typing, ⌘Z means what it means in any text field.
    func undoCommand() {
        if mapView?.window?.firstResponder is NSText {
            NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
            return
        }
        guard let after = afterClean, after.state == .waiting, !after.things.isEmpty, mayEditPlan() else { return }
        undoClean()
    }

    // MARK: What a clean, a Send to Trash and taking out copies share

    func runningApps() -> [PlanChecks.RunningApp] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard let id = app.bundleIdentifier else { return nil }
            return PlanChecks.RunningApp(bundleID: id, name: app.localizedName ?? id)
        }
    }

    /// Things are about to leave the disk. Nothing replaces the map meanwhile: a running scan stops, and the disk is read
    /// again afterwards, at full power if you were waiting for it. The flag stops the work between one thing and the next.
    func beginRemoval(_ progress: CleanProgress) -> LockedFlag {
        // Ghosts are for looking at: what's leaving is taken out of the real map.
        dropGhosts()
        factsOfSavedMap = false
        // What was said about the last clean is over now.
        message = nil
        if isScanning {
            scanOnceCleaned(hurry: scanIsHurrying)
            stopScan()
        }
        stopChecks()
        cleanProgress = progress
        // A clean that's waiting to be emptied stays on record: this one joins it.
        if afterClean == nil {
            takenOut = []
            lastPlanItems = []
            lastBackupItems = []
        }
        pendingCleaned = []
        let stop = LockedFlag()
        cleanStop = stop
        return stop
    }

    /// What has gone to the Trash since `beginRemoval`.
    func takePending() -> [CleanedThing] {
        defer { pendingCleaned = [] }
        return pendingCleaned
    }

    /// What's now in the Trash and can come back or be emptied, joined to a clean that's still waiting for that.
    func putOnRecord(_ things: [CleanedThing], oldTrashItems: [String] = [], oldTrashBytes: UInt64 = 0, failed: Int = 0, heldBack: Int = 0) {
        var all = things
        var old = oldTrashItems
        var ids = Dictionary(old.compactMap { path in Cleaner.identity(of: path).map { (path, $0) } }, uniquingKeysWith: { a, _ in a })
        var oldBytes = oldTrashBytes
        var bytes = things.reduce(UInt64(0)) { $0 &+ $1.bytes } &+ oldTrashBytes
        if let waiting = afterClean, waiting.state == .waiting {
            all = waiting.things + things
            old += waiting.oldTrashItems
            ids.merge(waiting.oldTrashIDs) { _, earlier in earlier }
            oldBytes &+= waiting.oldTrashBytes
            bytes &+= waiting.bytes
        }
        afterClean = AfterClean(
            things: all, bytes: bytes, includesOldTrash: !old.isEmpty, oldTrashBytes: oldBytes, oldTrashItems: old, oldTrashIDs: ids, failed: failed,
            heldBack: heldBack)
    }

    /// They've gone, or didn't. What's still planned is looked at again, the plan is written down, and a quit or a scan that
    /// was waiting goes ahead.
    func endRemoval() {
        if !plan.isEmpty { runChecks() }
        savePlan()
        if quitIfWaiting() { return }
        runScanAfterClean()
    }

    /// The map with what has left it, or come back, since it was last shown, and everything worked out from it again.
    func showWhatLeft(of cleaned: DiskTree?) {
        showDraft()
        guard let tree, isOnScreen(cleaned) else { return }
        treeVersion += 1
        resolvePlanSynchronously(in: tree)
        rebuildInsights()
        relayout(.settle)
        if isSearching { runSearch() }
    }

    /// The same while things are still going: each one visibly goes, without the ring being rebuilt thousands of times.
    func showProgress(of cleaned: DiskTree?) {
        let now = Date()
        guard now.timeIntervalSince(lastCleanFrame) > 0.1, isOnScreen(cleaned), showDraft(), tree != nil else { return }
        lastCleanFrame = now
        refreshRing(.live)
    }

    func didMove(
        _ path: String, to inTrash: String, identity: String?, item: PlanItem, trueBytes: [UInt32: UInt64], tree cleaned: DiskTree,
        linkedTo: String? = nil, note: String? = nil
    ) {
        // On record first, whatever else is going on: this is what makes it possible to bring it back.
        var thing = CleanedThing(itemID: item.id, title: item.title, original: path, inTrash: inTrash, bytes: 0, identity: identity)
        thing.linkedTo = linkedTo
        thing.note = note
        if let tree, isOnScreen(cleaned), let node = planPlaces.node(at: path, in: tree) {
            thing.bytes = takeOut(node, trueBytes: trueBytes[node])
        } else {
            // On another disk, it's not on this map. This is the size it had when it was planned.
            thing.bytes = item.lastKnownBytes / UInt64(max(item.paths.count, 1))
        }
        pendingCleaned.append(thing)
        let now = Date()
        if now.timeIntervalSince(lastCleanSave) > 0.5 {
            lastCleanSave = now
            savePlan()
        }
        showProgress(of: cleaned)
    }

    private func finishClean(
        work: [(item: PlanItem, paths: [String])], goneIDs: [String], failed: [String: [String]], oldTrashItems: [String], oldTrashBytes: UInt64,
        tree: DiskTree
    ) {
        cleanProgress = nil
        let things = takePending()
        let moved = Set(things.map(\.original))
        let fm = FileManager.default
        var cleanedItems: [PlanItem] = []
        var heldBack = 0
        for (original, going) in work {
            var item = original
            if things.contains(where: { $0.itemID == item.id }) { cleanedItems.append(original) }
            // What didn't go stays planned, so it's easy to see and fix. What no longer exists has nothing to stay for.
            let notReached = going.filter { !moved.contains($0) }
            let held = checks[item.id]?.heldPaths ?? []
            if item.excluded.isEmpty {
                let left = item.paths.filter { !moved.contains($0) && fm.fileExists(atPath: $0) }
                plan.items.removeAll { $0.id == item.id }
                if !left.isEmpty {
                    item.paths = left
                    plan.items.append(item)
                    heldBack += left.count
                }
            } else if notReached.isEmpty && held.isEmpty {
                plan.items.removeAll { $0.id == item.id }
            } else {
                heldBack += notReached.count + held.count
            }
        }
        for id in goneIDs { plan.items.removeAll { $0.id == id } }
        let oldTrash = !oldTrashItems.isEmpty
        if let old = plan.item(PlanItem.trashID), oldTrash || checks[PlanItem.trashID]?.canGo == true {
            cleanedItems.append(old)
            plan.items.removeAll { $0.id == PlanItem.trashID }
        }
        lastPlanItems += cleanedItems
        let failures = failed.values.reduce(0) { $0 + $1.count }
        if !things.isEmpty || oldTrash {
            putOnRecord(things, oldTrashItems: oldTrashItems, oldTrashBytes: oldTrashBytes, failed: failures, heldBack: heldBack)
        } else if failures > 0 {
            message =
                UIText.Messages.couldntMoveToTrash(failures)
        }
        rescanWhenBack = true
        refreshShownRows()
        showWhatLeft(of: tree)
        cleanFailures = cleanFailures.filter { plan.item($0.key) != nil }
        endRemoval()
    }
}
