import AppKit

/// Coordinates a batch of copies and the additional steps for a move.
extension AppModel {
    // MARK: Moving to a drive

    /// Copies what Backup has selected to its drive, one file at a time, proving every copy before anything else happens.
    /// A move then puts each file on record, leaves a note where it was unless notes are off, and sends the file to the
    /// Trash, on record like a clean, so Undo puts it back and emptying the Trash frees the space. A copy leaves the Mac as it was. It stops between files, and a file
    /// it's halfway through is left out whole: the original isn't touched until its copy is proved.
    func runBackup(copyOnly: Bool) {
        guard !isCleaning, let tree = workTree, !tree.isPartial, let destination = backup.destination else { return }
        guard let drive = connected(destination.drive) else {
            showTip(UIText.Messages.connectFirst(destination.drive.name))
            return
        }
        let ready = backupReady()
        guard !ready.items.isEmpty else {
            showTip(ready.problem ?? UIText.Messages.nothingSelectedForBackup)
            return
        }
        let items = ready.items
        let root = BackupDestination(drive: drive, folder: destination.folder).root
        let job = DriveJob(
            kind: copyOnly ? .copy : .move,
            title: copyOnly ? UIText.Inspector.Backup.copyingTo(drive.name) : UIText.Inspector.Backup.movingTo(drive.name),
            driveName: drive.name,
            entries: items.map { DriveJob.Entry(id: $0.path, title: $0.title, bytes: $0.bytes) })
        // The card it's shown on carries on from the one that was selected: the drive's room, what frees nothing, who picked it.
        job.room = DriveJob.Room(
            place: UIText.Inspector.Backup.place(destination.title, BackupPaths.macFolder), shortPlace: destination.title,
            capacity: drive.capacity, free: drive.free)
        job.source = sourceName
        job.agent = items.compactMap(\.agent).first
        let stop = copyOnly ? job.stop : beginRemoval(CleanProgress(done: 0, total: items.count, title: job.title))
        if !copyOnly {
            // Stopping the job stops the removal between files, and the other way round.
            cleanStop = job.stop
        }
        // Undo puts back everything that's waiting in the Trash, so it reselects what an earlier move sent there too. A copy
        // sends nothing there, and leaves the list as it is.
        if !copyOnly { lastBackupItems = BackupItem.joined(lastBackupItems, with: items) }
        driveJob = job
        let leavingNotes = leavesNotes
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: job.title)
        Task.detached(priority: .userInitiated) {
            defer { ProcessInfo.processInfo.endActivity(activity) }
            // Something an app has open, a film that's playing, say, stays: taking it away would break what's using it. A
            // run can take hours, and what was open when it began isn't what's open now, so the list is taken again.
            var estimate = copyOnly ? nil : BackupEstimate(items, in: tree)
            var open = copyOnly ? nil : OpenFiles.snapshot()
            var openAt = Date()
            for (index, item) in items.enumerated() {
                if job.stop.value || stop.value { break }
                await MainActor.run { job.begin(index) }
                if open != nil, Date().timeIntervalSince(openAt) > OpenFiles.goodFor {
                    open = OpenFiles.snapshot()
                    openAt = Date()
                }
                if let users = open?.users(of: item.path) {
                    let who = users.first.process
                    await MainActor.run { job.finish(index, .failed(UIText.Inspector.Backup.inUseBy(who))) }
                    continue
                }
                let target = BackupPaths.onDrive(item.path, under: root)
                var last = Date.distantPast
                let report: (DriveMover.Progress) -> Void = { p in
                    let now = Date()
                    guard now.timeIntervalSince(last) > 0.1 || p.bytes == p.of else { return }
                    last = now
                    Task { @MainActor in job.progress(index, phase: p.phase, bytes: p.bytes, of: p.of) }
                }
                let sent: (copied: DriveMover.Copied, note: MovedNote?)
                do {
                    guard drive.canCreateFile(at: target) else { throw DriveMover.Failure.driveMissing(drive.name) }
                    sent = try DriveMover.send(
                        item.path, to: target, drive: drive, move: !copyOnly, leavingNote: leavingNotes, stop: job.stop, progress: report)
                } catch {
                    let failure = DriveMover.failure(error, drive: drive.name, at: target)
                    await MainActor.run { job.finish(index, failure == .stopped ? .stopped : .failed(failure.text)) }
                    // Without its drive nothing else can go either.
                    if !DriveMover.driveIsThere(for: target) { break }
                    continue
                }
                guard drive.containsMountedFile(target), sent.copied.isCurrent(source: item.path) else {
                    if leavingNotes { sent.note?.removeNote() }
                    await MainActor.run { job.finish(index, .failed(DriveMover.Failure.changedWhileCopying.text)) }
                    break
                }
                if copyOnly {
                    let said = sent.copied.wasThere ? UIText.Inspector.Backup.alreadyOn(drive.name) : UIText.Inspector.Backup.copied
                    await MainActor.run {
                        job.finish(index, .done(said))
                        self.backup.items.removeAll { $0.path == item.path }
                        // No note for a copy: its hash is kept with Backup's own things, on the Mac.
                        self.recordCopy(target, on: drive, hash: sent.copied.hash, size: sent.copied.size)
                    }
                    continue
                }
                guard let note = sent.note else { continue }
                // On record, and written down, before the original goes anywhere: with no note, the record is all that
                // says where the file is.
                guard await self.rememberMoved(note) else {
                    if leavingNotes { note.removeNote() }
                    await MainActor.run {
                        self.recordCopy(target, on: drive, hash: sent.copied.hash, size: sent.copied.size)
                        job.finish(index, .failed(UIText.Inspector.Backup.copiedButOriginalStays(UIText.Messages.couldntSaveMoved)))
                    }
                    // The drive has a verified copy. Keep the original and the rest of the selection intact.
                    break
                }
                do {
                    guard !job.stop.value else { throw Cleaner.Failure.stopped }
                    guard drive.containsMountedFile(target), sent.copied.isCurrent(source: item.path) else {
                        throw Cleaner.Failure.copyDidNotMatch(item.path)
                    }
                    let moved = try Cleaner.trash(item.path)
                    let released = estimate?.moved(item.path) ?? 0
                    let node = tree.find(path: item.path) ?? tree.find(visible: item.path)
                    let share = node.map { [$0: released] } ?? [:]
                    await MainActor.run {
                        let plan = PlanItem(
                            id: PlanItem.id(movedToDrive: item.path), title: item.title, note: drive.name, tierRaw: Tier.yourCall.rawValue,
                            paths: [item.path],
                            lastKnownBytes: item.bytes)
                        self.didMove(
                            item.path, to: moved.place, identity: moved.identity, item: plan, trueBytes: share, tree: tree, note: note.notePath)
                        self.backup.items.removeAll { $0.path == item.path }
                        job.finish(
                            index, .done(sent.copied.wasThere ? UIText.Inspector.Backup.alreadyOn(drive.name) : UIText.Inspector.Backup.moved),
                            released: released)
                    }
                } catch Cleaner.Failure.lostInTrash {
                    // It did leave its place, so it's a moved file like any other. Only Undo can't bring it back.
                    let why = Cleaner.whyItFailed(Cleaner.Failure.lostInTrash(item.path)).text
                    await MainActor.run {
                        self.backup.items.removeAll { $0.path == item.path }
                        job.finish(index, .failed(why))
                    }
                } catch {
                    // The copy is proved and stays on the drive, but the original couldn't go, so it's on both, and neither a
                    // record nor a note may say otherwise.
                    note.removeNote()
                    await MainActor.run {
                        self.forgetMoved([note])
                        self.recordCopy(target, on: drive, hash: sent.copied.hash, size: sent.copied.size)
                    }
                    let why = Cleaner.whyItFailed(error).text
                    await MainActor.run { job.finish(index, .failed(UIText.Inspector.Backup.copiedButOriginalStays(why))) }
                }
            }
            await MainActor.run {
                job.end()
                self.saveBackup()
                if !copyOnly {
                    self.cleanProgress = nil
                    self.putOnRecord(self.takePending())
                    self.rescanWhenBack = true
                    self.refreshShownRows()
                    self.endRemoval()
                    self.showWhatLeft(of: tree)
                    let moved = job.doneCount
                    if moved > 0 { self.showTip(job.summary, for: 10, offeringUndo: true) }
                } else {
                    self.showTip(job.summary, for: 8)
                    // A quit was waiting for the copy to stop at a safe point.
                    if self.quitIfWaiting() { return }
                }
                self.refreshDrives()
                // A copy leaves both disks on screen while it runs: what's on the drive now is read again.
                self.applyGhosts(refreshed: copyOnly)
            }
        }
    }
}
