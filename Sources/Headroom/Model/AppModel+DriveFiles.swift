import AppKit

/// Operations on the drive side of the paired map and the common queue for drive jobs.
extension AppModel {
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
                return .done(
                    copied.wasThere ? UIText.Inspector.Backup.alreadyOn(SourceName(of: file.macPath).inText) : UIText.Inspector.Backup.copied)
            } catch {
                let failure = DriveMover.failure(error, drive: file.driveName, at: file.path)
                return failure == .stopped ? .stopped : .failed(failure.text)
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
            if job.stop.value { return .stopped }
            guard let expected else { return .failed(UIText.Inspector.Backup.noHashToCompareWith) }
            let report = Self.reporter(for: job, at: index)
            guard let found = try? DriveMover.hash(file.path, stop: job.stop, progress: { report(.checking, $0, file.bytes) }) else {
                if job.stop.value { return .stopped }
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
        guard let drive = destinationDrive else {
            showTip(UIText.Inspector.Backup.driveNotConnected(first.driveName))
            return
        }
        let notes = Dictionary(
            movedNotes.filter { self.drive(of: $0)?.id == drive.id }.map { ($0.pathOnDrive(mountedAt: drive.mountPath), $0) },
            uniquingKeysWith: { a, _ in a })
        let known = expectedHashes()
        runDriveJob(
            .deleteFromDrive, title: UIText.Inspector.Backup.deletingFrom(first.driveName), driveName: first.driveName, entries: Self.entries(files)
        ) {
            index, job in
            let file = files[index]
            let report = Self.reporter(for: job, at: index)
            let note = file.place == .moved ? notes[file.path] : nil
            if file.place == .moved, note == nil { return .failed(UIText.Inspector.Backup.couldntReadIt) }
            do {
                try DriveRemoval.trash(file, on: drive, expected: note?.sha256 ?? known[file.path], stop: job.stop) {
                    report(.checking, $0, file.bytes)
                }
            } catch let failure as DriveMover.Failure {
                return failure == .stopped ? .stopped : .failed(failure.text)
            } catch {
                return .failed(Cleaner.whyItFailed(error).text)
            }
            if let note {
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
    nonisolated static func reporter(for job: DriveJob, at index: Int) -> (DriveMover.Progress.Phase, UInt64, UInt64) -> Void {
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
        guard let path = BackupPaths.fromDriveTop(target, mount: drive.mountPath), !path.isEmpty else { return }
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

    /// Runs one piece of work per entry, one at a time, then tidies up and says how it went.
    func runDriveJob(
        _ kind: DriveJob.Kind, title: String, driveName: String, entries: [DriveJob.Entry],
        work: @escaping @Sendable (Int, DriveJob) async -> DriveJob.Step, after: @escaping @MainActor (DriveJob) -> Void
    ) {
        dropGhosts()
        let job = DriveJob(kind: kind, title: title, driveName: driveName, entries: entries)
        job.source = sourceName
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
            // What a run leaves to write down is written down before a quit that was waiting for it.
            after(job)
            if quitIfWaiting() { return }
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
