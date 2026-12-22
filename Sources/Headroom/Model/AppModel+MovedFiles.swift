import AppKit

/// Keeps the record of moved files and coordinates their notes, verification and return.
extension AppModel {
    // MARK: Moved files

    /// What's on record of the files moved to drives, and then the notes on the disk: the ones Headroom knows of, and any
    /// Spotlight knows that were written on another Mac or have moved with their folder. A note with no record gets one,
    /// and a record follows a note that moved (`MovedNote.reconciled`). A record whose note isn't found stays as it is.
    func loadMoved() {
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
        let found = found.filter { $0.isValidRecord && (known.contains($0.fileKey) || $0.hasNote) }
        let now = MovedNote.reconciled(movedNotes, with: found)
        let fileAt = Dictionary(now.map { ($0.notePath, $0.fileKey) }, uniquingKeysWith: { a, _ in a })
        noteFiles = Set(found.filter { fileAt[$0.notePath] == $0.fileKey }.map(\.notePath))
        if now != movedNotes { saveMoved(now, leavingNotes: leavesNotes) }
        if showGhosts { applyGhosts() }
    }

    /// Writes down what's on record of moved files. `backup.json` goes on keeping where their notes are, as it did before
    /// records were kept, for a version of Headroom from then, and with them any place it had whose folder isn't there now,
    /// as on a disk that's unplugged: a note there is looked for again next time.
    @discardableResult private func saveMoved(_ files: [MovedNote], leavingNotes: Bool) -> Bool {
        guard !HiddenNames.isOn else { return false }
        let next = MovedState(files: files, leavesNotes: leavingNotes ? nil : false)
        guard MovedStore.save(next) else {
            showTip(UIText.Inspector.Backup.couldntWrite(MovedStore.url.lastPathComponent), for: 8)
            return false
        }
        movedNotes = files
        leavesNotes = leavingNotes
        let own = Set(movedNotes.map(\.notePath))
        let unread = backup.notes.filter {
            !own.contains($0) && !FileManager.default.fileExists(atPath: ($0 as NSString).deletingLastPathComponent)
        }
        let places = own.sorted() + unread
        if places != backup.notes {
            backup.notes = places
            saveBackup()
        }
        return true
    }

    /// Only publish the move once its recovery record is on disk. The caller must keep the original on failure.
    func rememberMoved(_ file: MovedNote) -> Bool {
        var files = movedNotes.filter { $0.fileKey != file.fileKey }
        files.append(file)
        guard saveMoved(files, leavingNotes: leavesNotes) else { return false }
        if leavesNotes { noteFiles.insert(file.notePath) }
        return true
    }

    /// Takes moved files off record: each is back where it was, or gone from its drive. Nothing else takes one off.
    func forgetMoved(_ files: [MovedNote]) {
        let keys = Set(files.map(\.fileKey))
        guard movedNotes.contains(where: { keys.contains($0.fileKey) }) else { return }
        let staying = movedNotes.filter { !keys.contains($0.fileKey) }
        if saveMoved(staying, leavingNotes: leavesNotes) { noteFiles.subtract(files.map(\.notePath)) }
    }

    /// Remove from List: Headroom forgets a moved file. The file stays on its drive, and its note, when it has one, goes to
    /// the Trash, or it would be found again.
    func removeFromMoved(_ file: MovedNote) {
        guard !isCleaning else {
            showTip(UIText.Messages.headroomIsBusy)
            return
        }
        if file.hasNote {
            guard Cleaner.mayAct(on: file.notePath), (try? Cleaner.trash(file.notePath)) != nil else {
                showTip(UIText.Messages.notesNotRemoved(1), for: 8)
                return
            }
        }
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
            if saveMoved(movedNotes, leavingNotes: true) { writeNotes() }
        } else if noteFiles.isEmpty {
            saveMoved(movedNotes, leavingNotes: false)
        } else {
            notesAskedAbout = noteFiles.count
            asksRemoveNotes = true
        }
    }

    /// Notes are off from now on, and the note of every moved file goes to the Trash. The files stay on record, so they stay
    /// in Moved and can be moved back.
    func removeNotes() {
        guard leavesNotes, !isCleaning else { return }
        guard saveMoved(movedNotes, leavingNotes: false) else { return }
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
                let failure = DriveMover.failure(error, drive: drive.name, at: note.pathOnDrive(mountedAt: drive.mountPath))
                return failure == .stopped ? .stopped : .failed(failure.text)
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
        runNoteJob(.deleteFromDrive, title: UIText.Inspector.Backup.deletingFrom(notes[0].driveName), notes: notes) { note, job, index in
            let report = Self.reporter(for: job, at: index)
            guard let drive = await self.drive(of: note) else { return .failed(UIText.Inspector.Backup.driveNotConnected(note.driveName)) }
            let file = DriveFile(
                path: note.pathOnDrive(mountedAt: drive.mountPath), macPath: note.originalPath, bytes: note.size, place: .moved, driveName: drive.name
            )
            do {
                try DriveRemoval.trash(file, on: drive, expected: note.sha256, stop: job.stop) { report(.checking, $0, note.size) }
            } catch let failure as DriveMover.Failure {
                return failure == .stopped ? .stopped : .failed(failure.text)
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
}
