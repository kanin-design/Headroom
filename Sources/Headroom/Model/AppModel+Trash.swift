import AppKit

/// Undo a completed clean or finish reclaiming space by emptying the Trash.
extension AppModel {
    /// Puts everything back where it was, and the list back as it was, so it can be fixed and run again.
    func undoClean() {
        guard let after = afterClean, after.state == .waiting, mayEditPlan() else { return }
        let things = after.things
        let items = lastPlanItems
        let backupItems = lastBackupItems
        lastBackupItems = []
        let hadMoves = items.contains(where: \.isMove) || things.contains { $0.note != nil }
        let undoesJob = driveJob.map(after.holds) ?? false
        afterClean = nil
        cleanFailures = [:]
        // Until everything is back, nothing else starts, and quitting waits.
        isPuttingBack = true
        Task.detached(priority: .userInitiated) {
            var stayed: [CleanedThing] = []
            var movesUndone: [String] = []
            for thing in things.reversed() {
                do {
                    try Cleaner.putBack(thing)
                    // The file is back where it was, so it isn't a moved file any more: its record goes, and its note with it.
                    if let note = thing.note, MovedNote.isNote(note) { movesUndone.append(note) }
                } catch { stayed.append(thing) }
            }
            let left = Array(stayed.reversed())
            let back = Set(movesUndone)
            await MainActor.run {
                for item in items {
                    self.plan.remove(item.id)
                    self.plan.items.append(item)
                }
                if !back.isEmpty {
                    let files = self.movedNotes.filter { back.contains($0.notePath) }
                    for file in files { file.removeNote() }
                    self.forgetMoved(files)
                    // What was moved is selected for Backup again, so it can be moved again, or not.
                    for item in backupItems where !self.backup.has(item.path) && back.contains(MovedNote.notePath(for: item.path)) {
                        self.backup.items.append(item)
                    }
                    self.saveBackup()
                }
                // What didn't go back stays on record, while it's still in the Trash, so Undo can be tried again.
                let waiting = left.filter(Cleaner.isStillThat)
                if !waiting.isEmpty {
                    self.afterClean = AfterClean(things: waiting, bytes: waiting.reduce(0) { $0 &+ $1.bytes }, includesOldTrash: false)
                    self.lastBackupItems = backupItems.filter { !back.contains(MovedNote.notePath(for: $0.path)) }
                }
                self.isPuttingBack = false
                if self.quitIfWaiting() { return }
                if !left.isEmpty {
                    self.message = UIText.Messages.couldntPutBack(left.count)
                } else if let first = things.first {
                    // The run it undid has nothing left to say: its files are where they were.
                    if undoesJob { self.dismissDriveJob() }
                    let back = UIText.Messages.putBack(things.count, first: first.title)
                    self.showTip(
                        [back, hadMoves ? UIText.Messages.copiesRemain : nil].compactMap { $0 }.joined(separator: ". "), for: hadMoves ? 8 : 3.2)
                }
                self.refreshShownRows()
                if left.isEmpty, self.putBackWhatWasTakenOut() {
                    // Back to the picture it was: nothing needs reading again.
                    self.showWhatLeft(of: self.tree)
                    self.savePlan()
                    self.rescanWhenBack = true
                    if self.isScanning { self.restartScan() }
                } else {
                    // This map was drawn after those things had gone, so the disk has to be read again.
                    self.savePlan()
                    if let tree = self.tree { self.resolvePlanSynchronously(in: tree) }
                    self.restartScan()
                }
                // A scan asked for meanwhile joins the one that's running, or starts now.
                self.runScanAfterClean()
            }
        }
    }

    /// Leaves everything in the Trash and carries on. It shows up as what's already in the Trash from here on.
    func leaveInTrash() {
        guard mayEditPlan() else { return }
        afterClean = nil
        takenOut = []
        savePlan()
        refreshShownRows()
        rescanWhenBack = true
        rebuildInsights()
        refreshRing(.live)
    }

    /// The last step, and the only one that can't be undone. It's always your click.
    func emptyNow() {
        guard !isCleaning, var after = afterClean, after.state == .waiting else { return }
        message = nil
        after.state = .emptying
        afterClean = after
        // Nothing replaces the map while things are leaving it. The disk is read again afterwards.
        if isScanning {
            scanOnceCleaned(hurry: scanIsHurrying)
            stopScan()
        }
        let stop = LockedFlag()
        cleanStop = stop
        let things = after.things
        let oldItems = after.oldTrashItems, oldIDs = after.oldTrashIDs
        let expected = after.bytes
        let oldBytes = after.oldTrashBytes
        // Every disk this touches, so what comes back can be measured on each.
        let mounts = Set((things.map(\.inTrash) + oldItems).map(PathMath.mount))
        var before: [String: UInt64] = [:]
        for mount in mounts { before[mount] = VolumeFacts.read(path: mount)?.free }
        let measuredBefore = before
        let tree = self.tree
        Task.detached(priority: .userInitiated) {
            var failed = 0
            var didDelete = false
            for thing in things {
                // Quitting stops it between one thing and the next. What hasn't gone stays in the Trash, still on record.
                if stop.value { return await MainActor.run { self.emptyingStopped() } }
                do {
                    if try Cleaner.deleteForGood(thing) {
                        didDelete = true
                        await MainActor.run { self.didEmpty(thing.bytes, tree: tree) }
                    }
                } catch {
                    failed += 1
                }
            }
            if stop.value { return await MainActor.run { self.emptyingStopped() } }
            failed += Cleaner.deleteFromTrash(oldItems, identities: oldIDs)
            if !oldItems.isEmpty { didDelete = true }
            // The disk takes a moment to report what it got back.
            var got: UInt64 = 0
            if didDelete {
                for _ in 0..<20 {
                    var sum: UInt64 = 0
                    for (mount, free) in measuredBefore {
                        if let now = VolumeFacts.read(path: mount)?.free, now > free { sum &+= now - free }
                    }
                    got = max(got, sum)
                    if Double(got) >= Double(expected) * 0.98 || stop.value { break }
                    try? await Task.sleep(for: .milliseconds(150))
                }
            }
            let measured = got
            let failures = failed
            let couldMeasure = !measuredBefore.isEmpty
            await MainActor.run {
                self.finishEmpty(got: couldMeasure ? measured : expected, oldTrash: oldItems.isEmpty ? 0 : oldBytes, failed: failures, tree: tree)
            }
        }
    }

    private func didEmpty(_ bytes: UInt64, tree: DiskTree?) {
        guard isOnScreen(tree) else { return }
        moveFromTrashToFree(bytes)
        showProgress(of: tree)
    }

    /// Quitting stopped the emptying between one thing and the next. What hasn't gone waits in the Trash again, on record,
    /// to be emptied another time.
    private func emptyingStopped() {
        let fm = FileManager.default
        if var after = afterClean {
            after.things = after.things.filter { fm.fileExists(atPath: $0.inTrash) }
            after.oldTrashItems = after.oldTrashItems.filter { fm.fileExists(atPath: $0) }
            if after.oldTrashItems.isEmpty { after.oldTrashBytes = 0 }
            after.includesOldTrash = !after.oldTrashItems.isEmpty
            after.bytes = after.things.reduce(0) { $0 &+ $1.bytes } &+ after.oldTrashBytes
            after.state = .waiting
            afterClean = after.things.isEmpty && after.oldTrashItems.isEmpty ? nil : after
        }
        savePlan()
        if quitIfWaiting() { return }
        runScanAfterClean()
    }

    private func finishEmpty(got: UInt64, oldTrash: UInt64, failed: Int, tree: DiskTree?) {
        if var after = afterClean {
            // The run whose originals these were says so on its own card, for as long as that's there.
            if let driveJob, after.holds(driveJob) { driveJob.freed = got }
            after.state = .done(got: got)
            after.notDeleted = failed
            afterClean = after
        }
        if isOnScreen(tree) {
            moveFromTrashToFree(oldTrash)
            showDraft()
            treeVersion += 1
            refreshRing(.settle)
        }
        takenOut = []
        lastPlanItems = []
        savePlan()
        rescanWhenBack = false
        if quitIfWaiting() { return }
        // A short look at what you got, then the disk is read again so the numbers are exact: quietly, unless you asked for
        // a scan meanwhile.
        scanOnceCleaned()
        runScanAfterClean()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(failed > 0 ? 16 : 9))
            guard let self, case .done = self.afterClean?.state else { return }
            self.afterClean = nil
        }
    }
}
