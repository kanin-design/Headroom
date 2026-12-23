import CryptoKit
import XCTest

@testable import Headroom

/// Backup: the note a moved file leaves, the hash beside its copy, where a file goes on the drive, the copy that proves
/// itself before anything else happens, and the ghosts drawn from notes.
final class BackupTests: XCTestCase {
    private var folder: String!

    override func setUpWithError() throws {
        // In the home folder: Backup only moves what Headroom would let go, and that's not inside the system's temporary folders.
        folder = NSHomeDirectory() + "/Library/Caches/HeadroomBackupTests-\(UUID().uuidString.prefix(8))"
        try FileManager.default.createDirectory(atPath: folder + "/Mac/Films", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: folder + "/Drive", withIntermediateDirectories: true)
        // What's read on a drive is kept here, not with the app's own.
        let previous = DriveListings.folder
        DriveListings.folder = URL(fileURLWithPath: folder + "/listings")
        addTeardownBlock { DriveListings.folder = previous }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: folder)
    }

    /// The selected files' folders are open or closed from the moment the list starts, not by how long it has grown: ticking
    /// the eleventh file doesn't close them all at once.
    func testTheSelectedListsFoldersStayAsTheyStarted() {
        var open = AppModel.picksOpen(true, from: 0, to: 1)
        XCTAssertTrue(open, "a list that starts small starts open")
        for count in 1..<40 { open = AppModel.picksOpen(open, from: count, to: count + 1) }
        XCTAssertTrue(open, "and stays open as it grows past ten")
        open = AppModel.picksOpen(open, from: 40, to: 0)
        open = AppModel.picksOpen(open, from: 0, to: 50)
        XCTAssertFalse(open, "fifty at once, as an agent picks them, start closed")
        open = AppModel.picksOpen(open, from: 50, to: 3)
        XCTAssertFalse(open, "and stay so as some are taken off")
    }

    /// Both disks are put together by the number of each path, worked out a name at a time: it has to be the number of
    /// the path written out, which is how a thing is looked up afterwards.
    func testAPathsNumberWorkedOutByNameIsThatOfThePathWrittenOut() {
        let folders = ["", "Films", "Films/Season 01", "blåbær/ø", "a//b"], names = ["a.mkv", "Season 01", "ø.txt", "", "x/y"]
        for folder in folders {
            let inFolder = RuleBook.PathHash(folder)
            XCTAssertEqual(inFolder.key, RuleBook.hash(folder), "the folder itself: '\(folder)'")
            for name in names {
                let written = folder.isEmpty ? name : folder + "/" + name
                XCTAssertEqual(inFolder.adding(name).key, RuleBook.hash(written), "'\(name)' in '\(folder)'")
                XCTAssertEqual(inFolder.adding(name).adding("deeper").key, RuleBook.hash(written.isEmpty ? "deeper" : written + "/deeper"))
            }
        }
    }

    private func file(_ path: String, bytes: Int, seed: UInt8 = 7) throws -> String {
        var data = Data(count: bytes)
        data.withUnsafeMutableBytes { raw in
            for i in stride(from: 0, to: raw.count, by: 4096) { raw[i] = UInt8(truncatingIfNeeded: i / 4096) &+ seed }
        }
        try data.write(to: URL(fileURLWithPath: path))
        return path
    }

    private func sha(_ path: String) throws -> String {
        DriveMover.hex(SHA256.hash(data: try Data(contentsOf: URL(fileURLWithPath: path))))
    }

    private let drive = DriveInfo(
        name: "Spare", mountPath: "/Volumes/Spare", uuid: "6A1F-UUID", fileSystem: "exfat", capacity: 2_000_000_000_000,
        free: 1_000_000_000_000, isInternal: false, isReadOnly: false, isBoot: false)

    func testSendingAFileRejectsAnotherDriveOrAnEscapingPath() throws {
        let source = try file(folder + "/Mac/Films/a.mkv", bytes: 1024)
        let mount = driveAt(folder + "/Drive")
        for target in [folder + "/DriveOther/file", folder + "/Drive/../outside", folder + "/Drive/\u{0301}a/../file"] {
            XCTAssertThrowsError(try DriveMover.send(source, to: target, drive: mount, move: false, stop: LockedFlag()) { _ in })
            XCTAssertFalse(FileManager.default.fileExists(atPath: target))
        }
        XCTAssertEqual(BackupPaths.folder(folder + "/Drive/\u{0301}a", onDriveAt: mount.mountPath), "\u{0301}a")
    }

    func testTheExistingParentMustBelongToTheChosenDrive() throws {
        let mountPath = folder + "/Drive"
        var mount = driveAt(mountPath)
        let target = mountPath + "/new/Films/a.mkv"
        XCTAssertFalse(mount.canCreateFile(at: target))
        mount.uuid = try XCTUnwrap(Cleaner.diskID(of: mountPath))
        XCTAssertTrue(mount.canCreateFile(at: target))
        XCTAssertFalse(mount.canCreateFile(at: mountPath + "/../outside"))
        XCTAssertFalse(mount.canCreateFile(at: mountPath + "Other/file"))
        try FileManager.default.createSymbolicLink(atPath: mountPath + "/new", withDestinationPath: folder + "/Mac")
        XCTAssertFalse(mount.canCreateFile(at: target))
        XCTAssertFalse(mount.containsMountedFile(mountPath + "/new/Films"))
        XCTAssertFalse(mount.canCreateFile(at: mountPath + "/new/file"))
    }

    func testAReplacementAfterVerificationInvalidatesTheMove() throws {
        let source = try file(folder + "/Mac/Films/a.mkv", bytes: 4000)
        let target = folder + "/Drive/a.mkv"
        let copy = try DriveMover.copy(source, to: target, stop: LockedFlag()) { _ in }
        XCTAssertTrue(copy.isCurrent(source: source))
        try Data(repeating: 9, count: 4000).write(to: URL(fileURLWithPath: target), options: .atomic)
        XCTAssertFalse(copy.isCurrent(source: source))
    }

    func testACopyDoesNotDeleteAnUnrelatedDotUnderscoreFile() throws {
        let source = try file(folder + "/Mac/Films/a.mkv", bytes: 500)
        let beside = try file(folder + "/Drive/._a.mkv", bytes: 80)
        let before = try sha(beside)
        _ = try DriveMover.copy(source, to: folder + "/Drive/a.mkv", stop: LockedFlag()) { _ in }
        XCTAssertEqual(try sha(beside), before)
        XCTAssertThrowsError(try DriveMover.copy(source, to: source, stop: LockedFlag()) { _ in })
    }

    // MARK: The note

    func testANoteSaysWhereTheFileIsAndReadsBack() throws {
        let note = MovedNote(
            name: "Film (2026) - 1080p.mkv", size: 7_381_234_567, sha256: String(repeating: "ab", count: 32), driveName: "Spare",
            driveID: "6A1F-UUID",
            drivePath: "Media/Movies/Film (2026)/Film (2026) - 1080p.mkv", moved: Date(timeIntervalSince1970: 1_794_000_000),
            notePath: "/Users/x/Media/Movies/Film (2026)/Film (2026) - 1080p.mkv.hrmoved")
        let text = note.text
        XCTAssertTrue(text.hasPrefix(MovedNote.firstLine), "a person who opens it reads what it is first")
        XCTAssertTrue(text.contains("size: 7381234567"))
        XCTAssertEqual(MovedNote.parse(text, at: note.notePath), note)
        XCTAssertEqual(note.originalPath, "/Users/x/Media/Movies/Film (2026)/Film (2026) - 1080p.mkv")
        XCTAssertEqual(note.pathOnDrive(mountedAt: "/Volumes/Spare"), "/Volumes/Spare/Media/Movies/Film (2026)/Film (2026) - 1080p.mkv")
        XCTAssertTrue(MovedNote.isNote(note.notePath))
        XCTAssertFalse(MovedNote.isNote("/x/.hrmoved"))
    }

    func testUnusualFileNamesCannotStartAnotherLineInANote() {
        var note = moved("Film.mkv", at: folder + "/Mac/Films", on: nil)
        note.name = " 100% real\npath: elsewhere\r\n "
        note.driveName = "Studio\nDisk"
        note.drivePath = "Films/" + note.name
        XCTAssertFalse(note.text.contains("\npath: elsewhere"))
        XCTAssertEqual(MovedNote.parse(note.text, at: note.notePath), note)
        var other = note
        other.driveName = "Studio"
        other.drivePath = "Disk\n" + note.drivePath
        XCTAssertNotEqual(note.fileKey, other.fileKey)
    }

    func testANoteThatIsntOneIsNotRead() {
        XCTAssertNil(MovedNote.parse("Some file\nname: x\n", at: "/a.hrmoved"), "without a hash and a drive it's no note")
        let bad = "name: x\nsize: 1\nsha256: \(String(repeating: "a", count: 64))\ndrive: Spare\npath: ../../etc/passwd\n"
        XCTAssertNil(MovedNote.parse(bad, at: "/a.hrmoved"), "a note can't point outside its drive")
        let absolute = "name: x\nsize: 1\nsha256: \(String(repeating: "a", count: 64))\ndrive: Spare\npath: /etc/passwd\n"
        XCTAssertNil(MovedNote.parse(absolute, at: "/a.hrmoved"), "a note's drive path must be relative")
        let short = "name: x\nsize: 1\nsha256: abc\ndrive: Spare\npath: a\n"
        XCTAssertNil(MovedNote.parse(short, at: "/a.hrmoved"))
        // A line further down can't replace what the note said first.
        let twice = "name: x\nsize: 1\nsha256: \(String(repeating: "a", count: 64))\ndrive: Spare\npath: a/b\npath: c/d\n"
        XCTAssertEqual(MovedNote.parse(twice, at: "/a.hrmoved")?.drivePath, "a/b")
    }

    func testARecordWithAnUnsafeDrivePathCannotEscapeItsMount() throws {
        var note = moved("Film.mkv", at: folder + "/Mac/Films")
        note.drivePath = "../../outside"
        XCTAssertFalse(RelativePath.isValid(note.drivePath))
        let url = URL(fileURLWithPath: folder + "/moved.json")
        let state = MovedState(files: [note])
        try JSONEncoder().encode(state).write(to: url)
        XCTAssertNil(MovedStore.load(from: url))
        XCTAssertFalse(MovedStore.save(state, to: url))
        for path in ["", ".", "a/../b", "a//b", "/a", "a/", "a\0b"] {
            XCTAssertFalse(RelativePath.isValid(path))
        }
    }

    func testAHashBesideACopyFromBeforeIsStillRead() throws {
        let film = try file(folder + "/Drive/a film.mkv", bytes: 1000)
        try (String(repeating: "C", count: 64) + "  a film.mkv\n# size 1000 bytes\n").write(
            toFile: film + ".sha256", atomically: true, encoding: .utf8)
        XCTAssertEqual(Sidecar.hash(for: film), String(repeating: "c", count: 64))
        try "nonsense".write(toFile: film + ".sha256", atomically: true, encoding: .utf8)
        XCTAssertNil(Sidecar.hash(for: film))
    }

    // MARK: Where things go

    func testAFileKeepsItsWholePathInTheMacsFolder() {
        let mac = "Backup from Test"
        XCTAssertEqual(
            BackupPaths.relative("/Users/x/Downloads/F.mkv", folder: mac), "Backup from Test/Users/x/Downloads/F.mkv",
            "the home folder stays in the path")
        XCTAssertEqual(
            BackupPaths.relative("/System/Volumes/Data/Users/x/Downloads/F.mkv", folder: mac), "Backup from Test/Users/x/Downloads/F.mkv",
            "the path as the Finder shows it")
        XCTAssertEqual(
            BackupPaths.onDrive("/Users/x/Media/Movies/F.mkv", under: "/Volumes/Spare", folder: mac),
            "/Volumes/Spare/Backup from Test/Users/x/Media/Movies/F.mkv")
        XCTAssertEqual(
            BackupPaths.onDrive("/Users/x/Media/F.mkv", under: "/Volumes/Spare/Backups", folder: mac),
            "/Volumes/Spare/Backups/Backup from Test/Users/x/Media/F.mkv")
        XCTAssertEqual(BackupPaths.relative("/Users/Shared/Big.mov", folder: mac), "Backup from Test/Users/Shared/Big.mov")
        XCTAssertEqual(BackupPaths.relative("/Volumes/Other/Films/F.mkv", folder: mac), "Backup from Test/Volumes/Other/Films/F.mkv")
        XCTAssertTrue(BackupPaths.macFolder.hasPrefix("Backup from "), "named for this Mac")
        XCTAssertFalse(BackupPaths.macFolder.dropFirst("Backup from ".count).contains("/"), "one folder, whatever the Mac is called")
        XCTAssertEqual(BackupPaths.fromDriveTop("/Volumes/Spare/Media/F.mkv", mount: "/Volumes/Spare"), "Media/F.mkv")
        XCTAssertEqual(BackupDestination(drive: drive, folder: "Backups").root, "/Volumes/Spare/Backups")
        XCTAssertEqual(BackupDestination(drive: drive).root, "/Volumes/Spare")
    }

    func testDrivesAreNamedByTheirFileSystem() {
        XCTAssertEqual(DriveInfo.title(ofFileSystem: "apfs"), "APFS")
        XCTAssertEqual(DriveInfo.title(ofFileSystem: "exfat"), "exFAT")
        XCTAssertEqual(DriveInfo.title(ofFileSystem: "msdos"), "MS-DOS (FAT32)")
        XCTAssertEqual(DriveInfo.title(ofFileSystem: "hfs"), "Mac OS Extended")
        var fat = drive
        fat.fileSystem = "msdos"
        XCTAssertEqual(fat.largestFile, 4_294_967_295, "FAT32 can't hold a file over 4 GB")
        XCTAssertNil(drive.largestFile)
        var renamed = drive
        renamed.name = "Spare 2"
        renamed.mountPath = "/Volumes/Spare 2"
        XCTAssertTrue(renamed.isSame(as: drive), "a drive is itself by its ID, whatever it's called")
        let connected = DriveInfo.connected()
        XCTAssertEqual(connected.first?.isBoot, true, "the startup disk comes first")
        XCTAssertEqual(connected.first?.mountPath, "/")
        // Every connected drive says how much is free, whatever its file system: an exFAT drive once said nothing, and
        // Backup thought it full.
        for one in connected where !one.isReadOnly { XCTAssertGreaterThan(one.free, 0, "\(one.name) says it has space free") }
    }

    // MARK: The copy that proves itself

    func testACopyIsHashedReadBackAndGivenItsNameOnlyWhenItMatches() throws {
        let source = try file(folder + "/Mac/Films/a.mkv", bytes: 3_000_000)
        let target = folder + "/Drive/Media/Films/a.mkv"
        var phases: Set<String> = []
        let copied = try DriveMover.copy(source, to: target, stop: LockedFlag()) { p in phases.insert(p.phase == .copying ? "copy" : "check") }
        XCTAssertEqual(phases, ["copy", "check"], "it's read once to copy and once more, from the drive, to check")
        XCTAssertEqual(copied.hash, try sha(source))
        XCTAssertEqual(try sha(target), copied.hash)
        XCTAssertEqual(copied.size, 3_000_000)
        XCTAssertFalse(copied.wasThere)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source), "the original isn't touched")
        let dates = try FileManager.default.attributesOfItem(atPath: source)[.modificationDate] as? Date
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: target)[.modificationDate] as? Date, dates, "the copy keeps its date")
        XCTAssertFalse(
            try FileManager.default.contentsOfDirectory(atPath: folder + "/Drive/Media/Films").contains { $0.hasSuffix(".hrpart") },
            "no half copy is left")

        // Again: the same file is already there, so nothing is copied, and it's proved the same.
        let again = try DriveMover.copy(source, to: target, stop: LockedFlag()) { _ in }
        XCTAssertTrue(again.wasThere)
        XCTAssertEqual(again.hash, copied.hash)
    }

    func testSomethingElseAtTheTargetIsNeverReplaced() throws {
        let source = try file(folder + "/Mac/Films/a.mkv", bytes: 1_000_000)
        let target = try file(folder + "/Drive/a.mkv", bytes: 1_000_000, seed: 99)
        let before = try sha(target)
        XCTAssertThrowsError(try DriveMover.copy(source, to: target, stop: LockedFlag()) { _ in }) { error in
            XCTAssertEqual(error as? DriveMover.Failure, .differentFileThere(target))
        }
        XCTAssertEqual(try sha(target), before, "what was there is as it was")
        let other = try file(folder + "/Drive/b.mkv", bytes: 5)
        XCTAssertThrowsError(try DriveMover.copy(source, to: other, stop: LockedFlag()) { _ in })
    }

    func testAStoppedCopyLeavesNothingAndTheOriginalAlone() throws {
        let source = try file(folder + "/Mac/Films/a.mkv", bytes: 20_000_000)
        let target = folder + "/Drive/a.mkv"
        let stop = LockedFlag()
        XCTAssertThrowsError(
            try DriveMover.copy(source, to: target, stop: stop) { p in if p.bytes >= UInt64(FileBytes.chunk) { stop.value = true } }
        ) { error in
            XCTAssertEqual(error as? DriveMover.Failure, .stopped)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target), "nothing has the real name")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder + "/Drive"), [], "and no half copy is left")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source))
    }

    func testAMoveKeepsTheHashInTheNoteAndPutsNothingElseOnTheDrive() throws {
        let source = try file(folder + "/Mac/Films/Film.mkv", bytes: 2_000_000)
        let target = folder + "/Drive/Films/Film.mkv"
        var mount = drive
        mount.mountPath = folder + "/Drive"
        let sent = try DriveMover.send(source, to: target, drive: mount, move: true, stop: LockedFlag()) { _ in }
        let note = try XCTUnwrap(sent.note)
        XCTAssertEqual(note.drivePath, "Films/Film.mkv")
        XCTAssertEqual(note.sha256, try sha(source))
        XCTAssertEqual(MovedNote.read(at: source + ".hrmoved"), note, "the note on the Mac reads back as written")
        // Each small file on a large exFAT drive takes a 128 KB cluster: the drive gets the copy and nothing else.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder + "/Drive/Films"), ["Film.mkv"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: source), "removing the original is the Trash's job, afterwards")

        // A copy without a note leaves the Mac as it was, but for nothing.
        let other = try file(folder + "/Mac/Films/Other.mkv", bytes: 1_000_000)
        let copied = try DriveMover.send(other, to: folder + "/Drive/Films/Other.mkv", drive: mount, move: false, stop: LockedFlag()) { _ in }
        XCTAssertNil(copied.note)
        XCTAssertFalse(FileManager.default.fileExists(atPath: other + ".hrmoved"))
        XCTAssertEqual(copied.copied.hash, try sha(other), "the copy's hash, for Backup to keep on the Mac")
    }

    func testBringingBackProvesTheFileAgainstItsNote() throws {
        let source = try file(folder + "/Mac/Films/Film.mkv", bytes: 2_000_000)
        var mount = drive
        mount.mountPath = folder + "/Drive"
        let note = try XCTUnwrap(
            DriveMover.send(source, to: folder + "/Drive/Films/Film.mkv", drive: mount, move: true, stop: LockedFlag()) { _ in }.note)
        try FileManager.default.removeItem(atPath: source)
        XCTAssertEqual(DriveMover.verify(note, on: mount, stop: LockedFlag()), .fine)

        let back = try DriveMover.bringBack(note, from: mount, stop: LockedFlag()) { _ in }
        XCTAssertEqual(back.hash, note.sha256)
        XCTAssertEqual(try sha(source), note.sha256, "the file is back, the same to the last byte")
        XCTAssertTrue(FileManager.default.fileExists(atPath: note.pathOnDrive(mountedAt: mount.mountPath)), "and the drive keeps its copy")

        // A copy on the drive that changed isn't brought back, and isn't called verified.
        try FileManager.default.removeItem(atPath: source)
        _ = try file(note.pathOnDrive(mountedAt: mount.mountPath), bytes: 2_000_000, seed: 42)
        XCTAssertEqual(DriveMover.verify(note, on: mount, stop: LockedFlag()), .changed)
        XCTAssertThrowsError(try DriveMover.bringBack(note, from: mount, stop: LockedFlag()) { _ in })
        XCTAssertFalse(FileManager.default.fileExists(atPath: source), "nothing changed was brought back")
        try FileManager.default.removeItem(atPath: note.pathOnDrive(mountedAt: mount.mountPath))
        XCTAssertEqual(DriveMover.verify(note, on: mount, stop: LockedFlag()), .missing)
        XCTAssertEqual(DriveMover.verify(note, on: nil, stop: LockedFlag()), .driveMissing)
    }

    // MARK: The record, with or without a note

    private func moved(_ name: String, at folder: String, on driveID: String? = "6A1F-UUID", size: UInt64 = 1000) -> MovedNote {
        MovedNote(
            name: name, size: size, sha256: String(repeating: "ab", count: 32), driveName: "Spare", driveID: driveID,
            drivePath: "Backup from Mac/Films/" + name, moved: Date(timeIntervalSince1970: 1_794_000_000),
            notePath: folder + "/" + name + ".hrmoved")
    }

    /// With notes off, a move leaves nothing where the file was, and the record alone brings the file back.
    func testAMoveWithNotesOffLeavesNoNoteAndItsRecordBringsTheFileBack() throws {
        let source = try file(folder + "/Mac/Films/Film.mkv", bytes: 2_000_000)
        var mount = drive
        mount.mountPath = folder + "/Drive"
        let sent = try DriveMover.send(
            source, to: folder + "/Drive/Films/Film.mkv", drive: mount, move: true, leavingNote: false, stop: LockedFlag()
        ) { _ in }
        let record = try XCTUnwrap(sent.note)
        XCTAssertEqual(record.originalPath, source)
        XCTAssertEqual(record.sha256, try sha(source))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder + "/Mac/Films"), ["Film.mkv"], "no note beside it")
        XCTAssertFalse(record.hasNote)

        try FileManager.default.removeItem(atPath: source)
        XCTAssertEqual(DriveMover.verify(record, on: mount, stop: LockedFlag()), .fine)
        let back = try DriveMover.bringBack(record, from: mount, stop: LockedFlag()) { _ in }
        XCTAssertEqual(back.hash, record.sha256)
        XCTAssertEqual(try sha(source), record.sha256, "back where it was, the same to the last byte")
        // Taking the note away when there's none is nothing.
        record.removeNote()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder + "/Mac/Films"), ["Film.mkv"])
    }

    /// The note is a copy of the record: written again from the record, as turning notes back on does, it's the same file.
    func testANoteWrittenAgainFromItsRecordIsTheSameToTheLastByte() throws {
        let source = try file(folder + "/Mac/Films/Film.mkv", bytes: 1_000_000)
        var mount = drive
        mount.mountPath = folder + "/Drive"
        let record = try XCTUnwrap(
            DriveMover.send(source, to: folder + "/Drive/Films/Film.mkv", drive: mount, move: true, stop: LockedFlag()) { _ in }.note)
        let written = try XCTUnwrap(FileManager.default.contents(atPath: record.notePath))
        XCTAssertTrue(record.hasNote)

        // Through the file records are kept in, and back.
        let store = URL(fileURLWithPath: folder + "/moved.json")
        MovedStore.save(MovedState(files: [record], leavesNotes: false), to: store)
        let kept = try XCTUnwrap(MovedStore.load(from: store))
        XCTAssertEqual(kept.files, [record])
        XCTAssertEqual(kept.leavesNotes, false)

        try FileManager.default.removeItem(atPath: record.notePath)
        XCTAssertFalse(kept.files[0].hasNote)
        try DriveMover.writeNote(kept.files[0])
        XCTAssertEqual(FileManager.default.contents(atPath: record.notePath), written)
        // Writing it where it already is changes nothing, and it's never written over something else.
        XCTAssertNoThrow(try DriveMover.writeNote(record))
        var other = record
        other.drivePath = "Films/Another.mkv"
        XCTAssertThrowsError(try DriveMover.writeNote(other), "another file's note is there")
        XCTAssertEqual(FileManager.default.contents(atPath: record.notePath), written)
    }

    /// Only a file's own note is taken away with it: another file's note at that path, or something that isn't a note, stays.
    func testOnlyAFilesOwnNoteIsTakenAway() throws {
        let mine = moved("Film.mkv", at: folder + "/Mac/Films")
        var theirs = mine
        theirs.drivePath = "Backup from Mac/Elsewhere/Film.mkv"
        try DriveMover.writeNote(theirs)
        XCTAssertFalse(mine.hasNote, "the note there is for another file")
        mine.removeNote()
        XCTAssertTrue(FileManager.default.fileExists(atPath: mine.notePath))
        theirs.removeNote()
        XCTAssertFalse(FileManager.default.fileExists(atPath: mine.notePath))

        try "not a note".write(toFile: mine.notePath, atomically: true, encoding: .utf8)
        mine.removeNote()
        XCTAssertTrue(FileManager.default.fileExists(atPath: mine.notePath), "what isn't a note is nobody's to remove")
    }

    /// What was wrong before records were kept: a note that couldn't be read at launch, on a disk that was unplugged or in
    /// a folder that was locked, took its file out of Moved for good.
    func testARecordOutlivesANoteThatIsMissingOrUnreadable() {
        let film = moved("Film.mkv", at: "/Volumes/Unplugged/Films", size: 3000), show = moved("Show.mkv", at: "/Users/x/Shows")
        XCTAssertEqual(MovedNote.reconciled([show, film], with: []), [film, show], "no notes found: both stay, biggest first")
        XCTAssertEqual(MovedNote.reconciled([show, film], with: [show]), [film, show], "one note found: the other stays too")
    }

    /// A note with no record, from another Mac or from before records were kept, gets one.
    func testANoteWithoutARecordGetsOne() {
        let film = moved("Film.mkv", at: "/Users/x/Films"), show = moved("Show.mkv", at: "/Users/x/Shows")
        XCTAssertEqual(MovedNote.reconciled([], with: [film, show]), [film, show])
        XCTAssertEqual(MovedNote.reconciled([film], with: [film, show]), [film, show])
        // The same file's note in two folders, as after a folder is duplicated, is one moved file.
        var copy = film
        copy.notePath = "/Users/x/Films copy/Film.mkv.hrmoved"
        XCTAssertEqual(MovedNote.reconciled([], with: [copy, film]).map(\.fileKey), [film.fileKey])
        // A drive without an ID is told by its name.
        let unnamed = moved("Film.mkv", at: "/Users/x/Films", on: nil)
        XCTAssertEqual(MovedNote.reconciled([unnamed], with: [unnamed]), [unnamed])
        XCTAssertEqual(MovedNote.reconciled([film], with: [unnamed]).count, 1, "but a note from before IDs were kept can't take a record's place")
    }

    /// A note found somewhere else than its record says, with none left there, moved with its folder: the record follows.
    func testARecordFollowsANoteThatMovedWithItsFolder() {
        let film = moved("Film.mkv", at: "/Users/x/Films")
        var renamed = film
        renamed.notePath = "/Users/x/Movies/Film.mkv.hrmoved"
        XCTAssertEqual(MovedNote.reconciled([film], with: [renamed]), [renamed])
        XCTAssertEqual(renamed.originalPath, "/Users/x/Movies/Film.mkv", "so it's drawn, and moved back, where its folder is now")
        XCTAssertEqual(MovedNote.reconciled([film], with: [renamed, film]), [film], "while its own note is where it was, it stays")
        // It never moves to where another record is, and a note there for another file gets no second record.
        let other = moved("Other.mkv", at: "/Users/x/Movies")
        var clash = film
        clash.notePath = other.notePath
        XCTAssertEqual(Set(MovedNote.reconciled([film, other], with: [clash])), [film, other])
        XCTAssertEqual(MovedNote.reconciled([other], with: [clash]), [other])
    }

    func testRecordsAreKeptInAFileOfTheirOwn() throws {
        let store = URL(fileURLWithPath: folder + "/moved.json")
        XCTAssertNil(MovedStore.load(from: store), "nothing kept yet")
        let film = moved("Film.mkv", at: "/Users/x/Films")
        XCTAssertTrue(MovedStore.save(MovedState(files: [film]), to: store))
        XCTAssertEqual(MovedStore.load(from: store), MovedState(files: [film], leavesNotes: nil), "notes are left until they're turned off")
        // A file that can't be read is put aside, not written over: with notes off it's all that says where the files are.
        try "{ not json".write(to: store, atomically: true, encoding: .utf8)
        XCTAssertNil(MovedStore.load(from: store))
        XCTAssertEqual(try String(contentsOfFile: folder + "/moved-unreadable.json", encoding: .utf8), "{ not json")
        XCTAssertTrue(MovedStore.save(MovedState(files: [film]), to: store), "the unreadable original was quarantined before replacement")
        XCTAssertEqual(try String(contentsOfFile: folder + "/moved-unreadable.json", encoding: .utf8), "{ not json")
    }

    // MARK: Ghosts

    func testGhostsAreDrawnWhereTheFilesWereAndAreNothingButPictures() throws {
        let disk = FakeDisk()
        disk.file("/Volumes/Fake/Media/Movies/Here.mkv", 2_000_000_000, kind: .video)
        disk.finish()
        let tree = disk.tree
        let moved = MovedNote(
            name: "Gone.mkv", size: 5_000_000_000, sha256: String(repeating: "a", count: 64), driveName: "Spare", driveID: nil,
            drivePath: "Media/Movies/Gone.mkv", moved: Date(), notePath: "/Volumes/Fake/Media/Movies/Gone.mkv.hrmoved")
        let elsewhere = MovedNote(
            name: "Lost.mkv", size: 1, sha256: String(repeating: "b", count: 64), driveName: "Spare", driveID: nil,
            drivePath: "x/Lost.mkv", moved: Date(), notePath: "/Volumes/Fake/Nowhere/Lost.mkv.hrmoved")
        let picture = try XCTUnwrap(tree.withGhosts([moved, elsewhere]))
        XCTAssertEqual(picture.count, tree.count + 1, "a note in a folder the map doesn't have is left out")
        let ghost = UInt32(tree.count)
        XCTAssertTrue(picture.isGhost(ghost))
        XCTAssertFalse(tree.isGhost(ghost))
        XCTAssertEqual(picture.name(ghost), "Gone.mkv")
        XCTAssertEqual(picture.path(ghost), "/Volumes/Fake/Media/Movies/Gone.mkv")
        let movies = disk.node("/Volumes/Fake/Media/Movies")
        XCTAssertEqual(picture.totals[Int(movies)], tree.totals[Int(movies)] + 5_000_000_000, "drawn at its size")
        XCTAssertEqual(picture.children(movies).first, ghost, "biggest first, as everything else")
        XCTAssertTrue(picture.isInside(ghost, movies))
        XCTAssertEqual(picture.kindBytes(ghost).reduce(0, +), 0, "with no files of its own on the disk")
        XCTAssertNil(try? AgentLook.node("/Volumes/Fake/Media/Movies/Gone.mkv", in: picture), "a ghost can't be found to be selected")
        XCTAssertEqual(tree.totals[Int(movies)], 2_000_000_000, "and the real map is unchanged")
        XCTAssertNil(tree.withGhosts([elsewhere]))

        let layout = RingLayout.build(tree: picture, focus: movies, colorer: { _ in .zero }, sizes: RingSizes())
        XCTAssertEqual(layout.pieces.first { $0.node == ghost }?.role, .gone, "and it's drawn as a ghost")
        XCTAssertNotNil(picture.copy().ghosts[ghost], "a copy of the picture keeps its ghosts")
    }

    // MARK: Both sides

    func testWhatsBackedUpIsWhatsOnBothAndFoldersOfNothingElse() throws {
        let drive = folder + "/Drive2", mac = folder + "/Mac2/Media"
        for top in [drive, mac] {
            for sub in ["Kept", "Mixed"] { try FileManager.default.createDirectory(atPath: top + "/" + sub, withIntermediateDirectories: true) }
        }
        for (path, bytes) in [("Kept/a.mkv", 3_000_000), ("Kept/b.mkv", 2_000_000), ("Mixed/c.mkv", 4_000_000)] {
            _ = try file(drive + "/" + path, bytes: bytes)
            _ = try file(mac + "/" + path, bytes: bytes)
        }
        _ = try file(mac + "/Mixed/d.mkv", bytes: 20_000_000)
        let disk = FakeDisk(root: folder + "/Mac2")
        disk.file(mac + "/Kept/a.mkv", 3_000_000, kind: .video)
        disk.file(mac + "/Kept/b.mkv", 2_000_000, kind: .video)
        disk.file(mac + "/Mixed/c.mkv", 4_000_000, kind: .video)
        disk.file(mac + "/Mixed/d.mkv", 20_000_000, kind: .video)
        disk.finish()
        let pair = try XCTUnwrap(
            PairPicture.build(
                real: disk.tree, macFolder: disk.node(mac), macPath: mac, drivePath: drive, driveName: "Spare",
                notes: [], ghosts: false))
        func backedUp(_ path: String) -> Bool { pair.tree.find(path: path).map { pair.backedUp.contains($0) } ?? false }
        XCTAssertTrue(backedUp(mac + "/Kept/a.mkv"))
        XCTAssertTrue(backedUp(drive + "/Kept/a.mkv"), "on either half")
        XCTAssertTrue(backedUp(mac + "/Kept"), "a folder of nothing but backed-up files")
        XCTAssertTrue(backedUp(mac + "/Mixed/c.mkv"))
        XCTAssertFalse(backedUp(mac + "/Mixed/d.mkv"))
        XCTAssertFalse(backedUp(mac + "/Mixed"), "a folder with anything else in it isn't")
        XCTAssertFalse(pair.backedUp.contains(pair.macSide))
    }

    @MainActor
    func testListsCutFolderPathsBetweenFolders() {
        let forms = ListNames.folderForms("~/Media/TV/Lanterns (2025)/Season 01")
        XCTAssertEqual(
            forms,
            [
                "~/Media/TV/Lanterns (2025)/Season 01", "~/…/TV/Lanterns (2025)/Season 01",
                "~/…/Lanterns (2025)/Season 01", "~/…/Season 01",
            ])
        XCTAssertEqual(ListNames.folderForms("/Volumes/Spare/Films").last, "/…/Films")
        XCTAssertEqual(ListNames.folderForms("~/Films"), ["~/Films"])
        // Episodes listed together keep what tells them apart.
        let names = ListNames.forms(["Lanterns (2025) - S01E02 - 1080p.mkv", "Lanterns (2025) - S01E05 - 1080p.mkv"])
        XCTAssertNotEqual(names[0].last, names[1].last)
        XCTAssertTrue(names[0].last?.contains("S01E02") == true)
    }

    func testTheMacHalfKeepsTheMapsKeys() throws {
        let drive = folder + "/Drive4", top = folder + "/Mac4", mac = top + "/Media"
        for base in [drive, mac] { try FileManager.default.createDirectory(atPath: base + "/Kept", withIntermediateDirectories: true) }
        _ = try file(drive + "/Kept/a.mkv", bytes: 3_000_000)
        _ = try file(mac + "/Kept/a.mkv", bytes: 3_000_000)
        _ = try file(mac + "/b.mkv", bytes: 2_000_000)
        let disk = FakeDisk(root: top)
        disk.file(mac + "/Kept/a.mkv", 3_000_000, kind: .video)
        disk.file(mac + "/b.mkv", 2_000_000, kind: .video)
        disk.finish()
        func key(_ tree: DiskTree, _ node: UInt32) -> UInt64 { RingLayout.pathKey(MapTree(tree), node) }
        for (folderNode, macPath, drivePath) in [(disk.node(mac), mac, drive), (UInt32(0), disk.tree.rootPath, drive)] {
            let pair = try XCTUnwrap(
                PairPicture.build(
                    real: disk.tree, macFolder: folderNode, macPath: macPath, drivePath: drivePath,
                    driveName: "Spare", notes: [], ghosts: false))
            // What's on the Mac's half moves as the map's own pieces do when Backup comes and goes.
            for path in [mac + "/Kept", mac + "/Kept/a.mkv", mac + "/b.mkv"] {
                let onHalf = try XCTUnwrap(pair.tree.find(path: path), path)
                XCTAssertEqual(key(pair.tree, onHalf), key(disk.tree, disk.node(path)), path)
            }
            // And no two things that are drawn share a key, the drive's copies included.
            let keys = (0..<UInt32(pair.tree.count)).filter { pair.tree.totals[Int($0)] > 0 }.map { key(pair.tree, $0) }
            XCTAssertEqual(Set(keys).count, keys.count, "at \(macPath)")
        }
    }

    func testThePathNamesADiskOnlyWhenTheSelectorDoesnt() throws {
        let drive = folder + "/Drive3", mac = folder + "/Mac3/Media"
        for top in [drive, mac] { try FileManager.default.createDirectory(atPath: top + "/Kept", withIntermediateDirectories: true) }
        _ = try file(drive + "/Kept/a.mkv", bytes: 3_000_000)
        _ = try file(mac + "/Kept/a.mkv", bytes: 3_000_000)
        let disk = FakeDisk(root: folder + "/Mac3")
        disk.file(mac + "/Kept/a.mkv", 3_000_000, kind: .video)
        disk.finish()
        let pair = try XCTUnwrap(
            PairPicture.build(
                real: disk.tree, macFolder: disk.node(mac), macPath: mac, drivePath: drive, driveName: "Spare",
                notes: [], ghosts: false))
        func steps(_ focus: UInt32) -> [PathStep] {
            PathStep.steps(tree: pair.tree, focus: focus, pair: pair, bare: disk.tree, name: pair.tree.name)
        }
        // Free Up: the folders after the disk, which the selector names.
        let real = PathStep.steps(tree: disk.tree, focus: disk.node(mac + "/Kept"), pair: nil, bare: nil, name: disk.tree.name)
        // The fake disk keeps its files in a folder named by its path, under the disk.
        XCTAssertEqual(real.map(\.name).suffix(2), ["Media", "Kept"])
        XCTAssertFalse(real.contains { $0.name == "Fake" })
        // Both disks at a folder: the folder's path, the same on both, with no step of its own for "both".
        let both = steps(0)
        XCTAssertEqual(both.last?.name, "Media")
        XCTAssertFalse(both.contains { $0.stays || $0.name == "Both disks" })
        // The Mac's half: no disk step, and its folder goes to that half.
        let onMac = steps(try XCTUnwrap(pair.tree.find(path: mac + "/Kept")))
        XCTAssertEqual(onMac.map(\.name).suffix(2), ["Media", "Kept"])
        XCTAssertEqual(onMac[onMac.count - 2].go, .node(pair.macSide))
        XCTAssertFalse(onMac.contains { $0.stays })
        XCTAssertFalse(onMac.contains { $0.name == "This Mac" })
        // The drive's half: the drive first, with its symbol, never folded away.
        let onDrive = steps(try XCTUnwrap(pair.tree.find(path: drive + "/Kept")))
        XCTAssertEqual(onDrive.first?.name, "Spare")
        XCTAssertEqual(onDrive.map(\.name).suffix(2), ["Media", "Kept"])
        XCTAssertEqual(onDrive[0].symbol, "externaldrive")
        XCTAssertTrue(onDrive[0].stays)
        XCTAssertEqual(onDrive[onDrive.count - 2].go, .node(pair.driveSide))
    }

    func testBothSidesSayWhereEachFileIs() throws {
        // The drive's folder, on the disk: one file the same as the Mac's, one of a different size, one only there, one moved.
        let drive = folder + "/Drive"
        _ = try file(drive + "/same.mkv", bytes: 3_000_000)
        _ = try file(drive + "/changed.mkv", bytes: 2_000_000)
        _ = try file(drive + "/only-drive.mkv", bytes: 4_000_000)
        _ = try file(drive + "/moved.mkv", bytes: 5_000_000)
        _ = try file(drive + "/._same.mkv", bytes: 4096)
        // The Mac's folder, as a map has it, with the files on the disk to measure.
        let mac = folder + "/Mac/Films"
        _ = try file(mac + "/same.mkv", bytes: 3_000_000)
        _ = try file(mac + "/changed.mkv", bytes: 2_500_000)
        _ = try file(mac + "/only-mac.mkv", bytes: 6_000_000)
        let disk = FakeDisk(root: folder + "/Mac")
        disk.file(mac + "/same.mkv", 3_000_000, kind: .video)
        disk.file(mac + "/changed.mkv", 2_500_000, kind: .video)
        disk.file(mac + "/only-mac.mkv", 150_000_000, kind: .video)
        disk.file(mac + "/small.mkv", 6_000_000, kind: .video)
        disk.finish()
        let note = MovedNote(
            name: "moved.mkv", size: 5_000_000, sha256: String(repeating: "a", count: 64), driveName: "Spare", driveID: nil,
            drivePath: "moved.mkv", moved: Date(), notePath: mac + "/moved.mkv.hrmoved")
        let pair = try XCTUnwrap(
            PairPicture.build(
                real: disk.tree, macFolder: disk.node(mac), macPath: mac, drivePath: drive, driveName: "Spare",
                notes: [note], ghosts: true))
        let tree = pair.tree
        func place(_ path: String) -> PairPlace? { tree.find(path: path).flatMap { pair.places[$0] } }
        XCTAssertEqual(place(mac + "/same.mkv"), .both)
        XCTAssertEqual(place(drive + "/same.mkv"), .both)
        XCTAssertEqual(place(mac + "/changed.mkv"), .differs, "the same name at another size isn't the same file")
        XCTAssertEqual(place(mac + "/only-mac.mkv"), .onlyMac)
        XCTAssertEqual(place(mac + "/small.mkv"), .leftOut, "what Backup doesn't move isn't missing from the drive")
        XCTAssertEqual(place(drive + "/only-drive.mkv"), .onlyDrive)
        XCTAssertEqual(place(drive + "/moved.mkv"), .moved, "what a note says was moved is the drive's copy of it")
        XCTAssertNil(tree.find(path: drive + "/._same.mkv"), "the drive's bookkeeping files aren't drawn")
        let ghost = try XCTUnwrap(tree.ghosts.first?.key)
        XCTAssertEqual(pair.places[ghost], .moved, "and the Mac's side draws it as a ghost")
        XCTAssertEqual(pair.counts[.both]?.files, 1, "a file on both sides counts once")
        XCTAssertEqual(pair.counts[.onlyMac]?.bytes, 150_000_000)
        XCTAssertEqual(pair.counts[.moved]?.files, 1)
        XCTAssertNil(pair.counts[.missing])
        // The drive's half first, so it's on the right.
        XCTAssertEqual(tree.children(0).first, pair.driveSide)
        XCTAssertEqual(tree.name(pair.driveSide), "Spare")
        XCTAssertEqual(tree.name(pair.macSide), "This Mac")
        XCTAssertEqual(
            tree.totals[Int(pair.macSide)], disk.tree.totals[Int(disk.node(mac))] + 5_000_000, "the Mac's side at its size, with the ghost")
        XCTAssertEqual(pair.macBytes, disk.tree.totals[Int(disk.node(mac))], "the middle says what's really on the Mac")
        XCTAssertEqual(tree.bytesHere(pair.macSide), pair.macBytes, "and so does the Mac's half")
        // A file picked on the drive's half knows where it goes on the Mac.
        let picked = try XCTUnwrap(tree.find(path: drive + "/only-drive.mkv").flatMap { pair.driveFile($0) })
        XCTAssertEqual(picked.path, drive + "/only-drive.mkv")
        XCTAssertEqual(picked.macPath, mac + "/only-drive.mkv")
        XCTAssertEqual(picked.place, .onlyDrive)
        XCTAssertEqual(picked.bytes, 4_000_000)
        XCTAssertNil(pair.driveFile(pair.macSide), "only the drive's files")

        // A note whose file is gone from the drive says so.
        try FileManager.default.removeItem(atPath: drive + "/moved.mkv")
        let after = try XCTUnwrap(
            PairPicture.build(
                real: disk.tree, macFolder: disk.node(mac), macPath: mac, drivePath: drive, driveName: "Spare",
                notes: [note], ghosts: true))
        XCTAssertEqual(after.counts[.missing]?.files, 1)
    }

    func testDriveListingKeepsWhatWasRead() {
        let file = DriveListing.File(size: 10, allocated: 16, modified: 1)
        var listing = DriveListing(
            files: ["Backup/Films/a.mkv": file, "Backup/Films/Series/b.mkv": file], folders: ["Backup/Films": Date(timeIntervalSince1970: 100)])
        XCTAssertEqual(listing.readAt("Backup/Films/Series"), Date(timeIntervalSince1970: 100), "a folder inside one that was read was read too")
        XCTAssertNil(listing.readAt("Backup"), "the folder above wasn't")
        XCTAssertEqual(listing.files(under: "Backup/Films").keys.sorted(), ["Series/b.mkv", "a.mkv"])
        XCTAssertEqual(listing.files(under: "Backup/Films/Series").keys.sorted(), ["b.mkv"])
        // A folder read again since has its own date, and only that one.
        listing.folders["Backup/Films/Series"] = Date(timeIntervalSince1970: 200)
        XCTAssertEqual(listing.readAt("Backup/Films/Series"), Date(timeIntervalSince1970: 200))
        XCTAssertEqual(listing.readAt("Backup/Films"), Date(timeIntervalSince1970: 100))
    }

    /// The Mac's Films/Season has one file the drive has too and one it doesn't, and Films has a file of its own.
    private func seasonOnBothSides() throws -> (disk: FakeDisk, mac: String, drive: String) {
        let drive = folder + "/Drive"
        let mac = folder + "/Mac/Films"
        try FileManager.default.createDirectory(atPath: drive + "/Season", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: mac + "/Season", withIntermediateDirectories: true)
        _ = try file(drive + "/Season/a.mkv", bytes: 3_000_000)
        _ = try file(mac + "/Season/a.mkv", bytes: 3_000_000)
        _ = try file(mac + "/Season/b.mkv", bytes: 6_000_000)
        // Something beside Season, so Films isn't drawn as one with it.
        _ = try file(mac + "/c.mkv", bytes: 5_000_000)
        let disk = FakeDisk(root: folder + "/Mac")
        disk.file(mac + "/Season/a.mkv", 3_000_000, kind: .video)
        disk.file(mac + "/Season/b.mkv", 150_000_000, kind: .video)
        disk.file(mac + "/c.mkv", 120_000_000, kind: .video)
        disk.finish()
        return (disk, mac, drive)
    }

    func testHalvesAreEqualAndAFolderIsCutByPlace() throws {
        let (disk, mac, drive) = try seasonOnBothSides()
        let pair = try XCTUnwrap(
            PairPicture.build(
                real: disk.tree, macFolder: disk.node(mac), macPath: mac, drivePath: drive, driveName: "Spare",
                notes: [], ghosts: false))
        let tree = pair.tree
        XCTAssertTrue(tree.twoSides)
        let layout = RingLayout.build(tree: tree, focus: 0, colorer: { pair.colour($0) }, byPlace: true)
        let halves = layout.pieces.filter { $0.ring == 0 }
        XCTAssertEqual(halves.map(\.node), [pair.driveSide, pair.macSide], "the drive's half, then the Mac's")
        XCTAssertEqual(halves[0].sweep, halves[1].sweep, accuracy: 0.0001, "each half is half, whatever it holds")
        XCTAssertEqual(halves[0].sweep, .pi, accuracy: 0.0001)
        // The Mac's Season is drawn as two stretches, on both and only on this Mac, each over its own file.
        let season = try XCTUnwrap(tree.find(path: mac + "/Season"))
        let stretches = layout.pieces.enumerated().filter { $0.element.node == season && $0.element.ring == 1 }
        XCTAssertEqual(stretches.count, 2)
        XCTAssertEqual(stretches[0].element.color, PairPlace.both.colour, "what's on both comes first")
        XCTAssertEqual(stretches[1].element.color, PairPlace.onlyMac.colour)
        // In Map's colours, each stretch is Season, in Season's colour, not that of the first thing over it.
        let inMap = RingLayout.build(tree: tree, focus: 0, colorer: { pair.colour($0) })
        let mapStretches = inMap.pieces.filter { $0.node == season && $0.ring == 1 }
        XCTAssertEqual(mapStretches.count, 2)
        XCTAssertTrue(mapStretches.allSatisfy { $0.color == pair.colour(season) })
        for (index, stretch) in stretches {
            let inside = layout.pieces.filter { $0.parent == Int32(index) }
            XCTAssertEqual(inside.count, 1, "each stretch holds its own file")
            XCTAssertEqual(inside.first?.color, stretch.color)
            XCTAssertGreaterThanOrEqual(inside.first?.a0 ?? 0, stretch.a0 - 0.0001)
            XCTAssertLessThanOrEqual(inside.first?.a1 ?? 0, stretch.a1 + 0.0001)
        }
        // Each thing knows its copy on the other half, both ways, by where it is from the folder.
        let macA = try XCTUnwrap(tree.find(path: mac + "/Season/a.mkv")), driveA = try XCTUnwrap(tree.find(path: drive + "/Season/a.mkv"))
        XCTAssertEqual(pair.counterpart(macA), driveA)
        XCTAssertEqual(pair.counterpart(driveA), macA)
        XCTAssertEqual(pair.counterpart(season), tree.find(path: drive + "/Season"))
        XCTAssertNil(pair.counterpart(try XCTUnwrap(tree.find(path: mac + "/Season/b.mkv"))), "only on this Mac")
        XCTAssertEqual(pair.macNode(for: mac + "/Season/b.mkv"), tree.find(path: mac + "/Season/b.mkv"))
        XCTAssertEqual(pair.realOf[macA], disk.node(mac + "/Season/a.mkv"), "and its place in the map")
        // A folder the drive doesn't have at all still gets its half, empty.
        let none = try XCTUnwrap(
            PairPicture.build(
                real: disk.tree, macFolder: disk.node(mac), macPath: mac, drivePath: drive + "/Nothing", driveName: "Spare",
                notes: [], ghosts: false))
        let emptyHalves = RingLayout.build(tree: none.tree, focus: 0, colorer: { none.colour($0) }).pieces.filter { $0.ring == 0 }
        XCTAssertEqual(emptyHalves.count, 2)
        XCTAssertEqual(emptyHalves.first?.size, 0)
    }

    func testWrongDiskOrRedirectDoesNotReplaceTheOfflineListing() throws {
        let (disk, mac, drive) = try seasonOnBothSides()
        let wrong = driveAt(folder)
        let stored = ["previous.txt": DriveListing.File(size: 42, allocated: 512, modified: 1)]
        DriveListings.record(wrong.id, folder: "", files: stored)
        XCTAssertNil(
            PairPicture.build(
                real: disk.tree, macFolder: disk.node(mac), macPath: mac, drivePath: drive, driveName: wrong.name,
                notes: [], ghosts: false, listingDrive: wrong))
        XCTAssertEqual(DriveListings.snapshot(wrong.id, under: "")?.files, stored)

        var volume = wrong
        volume.uuid = try XCTUnwrap(Cleaner.diskID(of: folder))
        let redirected = folder + "/redirected"
        try FileManager.default.createSymbolicLink(atPath: redirected, withDestinationPath: drive)
        XCTAssertNil(DriveListings.readAndRecord(redirected, on: volume))
        XCTAssertNil(DriveListings.snapshot(volume.id, under: "redirected"))
        let empty = try XCTUnwrap(DriveListings.readAndRecord(folder + "/Future/Folder", on: volume))
        XCTAssertTrue(empty.isWhole)
        XCTAssertEqual(DriveListings.snapshot(volume.id, under: "Future/Folder")?.files, [:])
    }

    func testAnOfflinePairCanStopBeforeAllocatingOrReadingAListing() throws {
        let (disk, mac, drive) = try seasonOnBothSides()
        let stop = LockedFlag()
        stop.value = true
        XCTAssertNil(
            PairPicture.build(
                real: disk.tree, macFolder: disk.node(mac), macPath: mac, drivePath: drive, driveName: "Spare",
                notes: [], ghosts: false, online: false, listingDrive: driveAt(folder), stop: stop))
    }

    func testTheDrivesHalfIsDrawnFromWhatWasReadWhenItsUnplugged() throws {
        let (disk, mac, drive) = try seasonOnBothSides()
        var volume = driveAt(folder)
        volume.uuid = try XCTUnwrap(Cleaner.diskID(of: folder))
        let read = try XCTUnwrap(
            PairPicture.build(
                real: disk.tree, macFolder: disk.node(mac), macPath: mac, drivePath: drive, driveName: "Spare",
                notes: [], ghosts: false, online: true, listingDrive: volume))
        XCTAssertTrue(read.online)
        XCTAssertEqual(read.counts[.both]?.files, 1)
        // Unplugged: the file is gone from where it was read, but the listing still has it.
        try FileManager.default.removeItem(atPath: drive + "/Season/a.mkv")
        let offline = try XCTUnwrap(
            PairPicture.build(
                real: disk.tree, macFolder: disk.node(mac), macPath: mac, drivePath: drive, driveName: "Spare",
                notes: [], ghosts: false, online: false, listingDrive: volume))
        XCTAssertFalse(offline.online)
        XCTAssertNotNil(offline.readAt)
        XCTAssertEqual(offline.counts[.both]?.files, 1, "drawn from what was read")
        XCTAssertNotEqual(offline.colour(offline.driveSide), read.colour(read.driveSide), "and it steps back")
        // A drive never read has an empty half.
        let never = try XCTUnwrap(
            PairPicture.build(
                real: disk.tree, macFolder: disk.node(mac), macPath: mac, drivePath: drive, driveName: "Other",
                notes: [], ghosts: false, online: false, listingDrive: driveAt(folder)))
        XCTAssertNil(never.readAt)
        XCTAssertNil(never.counts[.both])
        XCTAssertEqual(never.driveBytes, 0)
    }

    func testLocationsUsedBeforeAreKeptWithTheirFolders() throws {
        // A file from before locations were kept: the drives used, and where files go now.
        let nas = DriveInfo(
            name: "NAS", mountPath: "/Volumes/Media", uuid: nil, fileSystem: "smbfs", capacity: 8_000_000_000_000,
            free: 3_000_000_000_000, isInternal: false, isReadOnly: false, isBoot: false)
        var state = BackupState()
        state.knownDrives = [drive, nas]
        state.destination = BackupDestination(drive: nas, folder: "Backups/Mac")
        XCTAssertEqual(state.usedLocations.map(\.title), ["Spare", "NAS › Mac"], "each drive used, the one in use at its folder")
        let old = try JSONDecoder().decode(BackupState.self, from: JSONEncoder().encode(state))
        XCTAssertNil(old.locations)
        XCTAssertEqual(old.usedLocations.map(\.root), ["/Volumes/Spare", "/Volumes/Media/Backups/Mac"])

        // Another folder on the same server is a location of its own; choosing one again doesn't add it twice.
        state.use(BackupDestination(drive: nas, folder: "Archive"))
        state.use(BackupDestination(drive: drive))
        XCTAssertEqual(state.usedLocations.map(\.root), ["/Volumes/Spare", "/Volumes/Media/Backups/Mac", "/Volumes/Media/Archive"])
        XCTAssertEqual(state.destination?.root, "/Volumes/Spare")
        XCTAssertEqual(state.knownDrives.count, 2)
        let kept = try JSONDecoder().decode(BackupState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(kept.usedLocations.map(\.id), state.usedLocations.map(\.id), "kept between launches")
        XCTAssertTrue(nas.isNetwork)
        XCTAssertFalse(drive.isNetwork)
    }

    func testAFolderIsOnTheDiskItIsReallyOn() throws {
        // Wherever it is, the system says which disk: a folder in the home folder, or a cloud folder in it, is the startup disk's.
        let home = try XCTUnwrap(DriveInfo.holding(NSHomeDirectory()))
        XCTAssertTrue(home.isBoot)
        XCTAssertEqual(home.mountPath, "/")
        let boot = try XCTUnwrap(DriveInfo.mounted(at: "/"))
        XCTAssertTrue(boot.isSame(as: home))
        XCTAssertNil(DriveInfo.mounted(at: "/Volumes/Nothing Mounted Here"))
        XCTAssertNil(DriveInfo.holding("/Volumes/Nothing Mounted Here/Backups"))
        // A folder reads from the top of its drive, wherever that's mounted, spelled as the system spells it.
        XCTAssertEqual(PathMath.canonical("/tmp"), "/private/tmp")
        XCTAssertEqual(BackupPaths.folder("/private/tmp/mnt/Share/Backups/Mac", onDriveAt: "/private/tmp/mnt/Share"), "Backups/Mac")
        XCTAssertEqual(BackupPaths.folder("/Volumes/Spare", onDriveAt: "/Volumes/Spare"), "")
        XCTAssertEqual(BackupPaths.folder("/Users/x/Backups", onDriveAt: "/"), "Users/x/Backups")
        XCTAssertNil(BackupPaths.folder("/Volumes/Spare2/Backups", onDriveAt: "/Volumes/Spare"), "another drive with a longer name")
        XCTAssertNil(BackupPaths.folder("/tmp/mnt/Share/Backups", onDriveAt: "/private/tmp/mnt/Share"), "spelled two ways, it isn't read wrong")
    }

    func testABackupFileFromBeforePicksWereKeptStillReads() throws {
        let old = #"{"items":[],"keep":["/Users/x/Keep"],"knownDrives":[],"notes":["/Users/x/a.mkv.hrmoved"]}"#
        let state = try JSONDecoder().decode(BackupState.self, from: Data(old.utf8))
        XCTAssertEqual(state.keep, ["/Users/x/Keep"])
        XCTAssertEqual(state.notes, ["/Users/x/a.mkv.hrmoved"])
        XCTAssertNil(state.drivePicks)
    }

    /// The drive's bar fills with what has really been written there, not with the run's progress, which counts checking too;
    /// a failed copy is taken away again, and what was freed leaves out a file whose other copy stays.
    @MainActor
    func testRunCountsWhatLandedAndWhatFreed() {
        let job = DriveJob(
            kind: .move, title: "Moving", driveName: "Drive",
            entries: [
                DriveJob.Entry(id: "/a", title: "a", bytes: 100),
                DriveJob.Entry(id: "/b", title: "b", bytes: 50),
                DriveJob.Entry(id: "/c", title: "c", bytes: 30),
            ])
        job.begin(0)
        job.progress(0, phase: .copying, bytes: 40, of: 100)
        XCTAssertEqual(job.landed, 40)
        XCTAssertEqual(job.fraction, 40.0 / 360.0, accuracy: 0.0001)
        job.progress(0, phase: .checking, bytes: 10, of: 100)
        XCTAssertEqual(job.landed, 100)
        job.finish(0, .done("Moved"), released: 100)
        job.begin(1)
        job.progress(1, phase: .copying, bytes: 50, of: 50)
        job.finish(1, .done("Moved"))
        job.begin(2)
        job.progress(2, phase: .copying, bytes: 20, of: 30)
        XCTAssertEqual(job.landed, 170)
        job.finish(2, .failed("Not enough room"))
        job.end()
        XCTAssertEqual(job.landed, 150)
        XCTAssertEqual(job.doneBytes, 150)
        XCTAssertEqual(job.released, 100)
    }

    @MainActor
    func testVerificationProgressAndLateReports() {
        let job = DriveJob(kind: .deleteFromDrive, title: "Delete", driveName: "Test", entries: [.init(id: "a", title: "a", bytes: 100)])
        job.begin(-1)
        job.begin(0)
        job.progress(0, phase: .checking, bytes: 40, of: 100)
        job.progress(0, phase: .checking, bytes: 15, of: 100)
        XCTAssertEqual(job.fileFraction, 0.4, accuracy: 0.0001)
        XCTAssertEqual(job.fraction, 0.4, accuracy: 0.0001)
        XCTAssertEqual(job.landed, 0)
        job.finish(0, .done("OK"))
        job.progress(0, phase: .checking, bytes: 50, of: 100)
        job.finish(0, .failed("late"))
        job.end()
        XCTAssertEqual(job.doneCount, 1)
        XCTAssertEqual(job.failedCount, 0)
        XCTAssertEqual(job.fraction, 1)
        XCTAssertEqual(job.landed, 0)
    }

    func testBackupCreditsOnlyTheLastSuccessfulHardLink() {
        let disk = FakeDisk()
        let a = "/Volumes/Fake/a", b = "/Volumes/Fake/b"
        disk.linked(a, b, 4_000_000)
        disk.finish()
        let items = [a, b].map { BackupItem(path: $0, title: $0, bytes: 4_000_000) }
        for order in [[a, b], [b, a]] {
            var estimate = BackupEstimate(items, in: disk.tree)
            XCTAssertEqual(estimate.summary.frees, 4_000_000)
            XCTAssertEqual(estimate.moved(order[0]), 0)
            XCTAssertEqual(estimate.moved(order[0]), 0)
            XCTAssertEqual(estimate.moved(order[1]), 4_000_000)
            XCTAssertEqual(estimate.moved(order[1]), 0)
        }
        var partial = BackupEstimate([items[0]], in: disk.tree)
        XCTAssertEqual(partial.moved(a), 0)
    }

    // MARK: What a file has besides its bytes

    private func mode(of path: String) throws -> UInt16 {
        var info = stat()
        guard lstat(path, &info) == 0 else { throw POSIXError(.ENOENT) }
        return UInt16(info.st_mode & 0o777)
    }

    private func attribute(_ name: String, of path: String) -> Data? {
        let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size >= 0 else { return nil }
        var value = Data(count: size)
        let got = value.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
        return got == size ? value : nil
    }

    private func set(_ name: String, _ value: Data, on path: String) {
        XCTAssertEqual(value.withUnsafeBytes { setxattr(path, name, $0.baseAddress, value.count, 0, XATTR_NOFOLLOW) }, 0, name)
    }

    private func driveAt(_ path: String) -> DriveInfo {
        var mount = drive
        mount.mountPath = path
        return mount
    }

    /// A file's permissions are its own on a drive that keeps them, on record and in the note, and its own again when it's
    /// back: a program can still be run, and a file nobody was to change still can't be.
    func testAFileKeepsItsPermissionsThereAndBack() throws {
        for (name, permissions) in [("tool", UInt16(0o755)), ("master.mov", UInt16(0o444)), ("notes.txt", UInt16(0o600))] {
            let source = try file(folder + "/Mac/Films/" + name, bytes: 300_000)
            XCTAssertEqual(chmod(source, mode_t(permissions)), 0)
            let mount = driveAt(folder + "/Drive")
            let note = try XCTUnwrap(
                DriveMover.send(source, to: folder + "/Drive/Films/" + name, drive: mount, move: true, stop: LockedFlag()) { _ in }.note)
            XCTAssertEqual(note.mode, permissions, name)
            XCTAssertEqual(try mode(of: folder + "/Drive/Films/" + name), permissions, "\(name) on the drive")
            XCTAssertEqual(MovedNote.read(at: note.notePath)?.mode, permissions, "the note says so too")
            XCTAssertTrue(note.text.hasSuffix("mode: " + String(permissions, radix: 8) + "\n"), note.text)

            XCTAssertEqual(chmod(source, 0o644), 0)
            try FileManager.default.removeItem(atPath: source)
            _ = try DriveMover.bringBack(note, from: mount, stop: LockedFlag()) { _ in }
            XCTAssertEqual(try mode(of: source), permissions, "\(name), back")
            XCTAssertEqual(try sha(source), note.sha256)
            XCTAssertEqual(chmod(source, 0o644), 0)
            XCTAssertEqual(chmod(folder + "/Drive/Films/" + name, 0o644), 0)
        }
    }

    /// A file moved before permissions were kept has none on record, and a note from then has no line for them: it comes back
    /// with the drive's copy's, where the drive keeps them, as it did.
    func testAFileMovedBeforePermissionsWereKeptStillComesBack() throws {
        let source = try file(folder + "/Mac/Films/Film.mkv", bytes: 300_000)
        let mount = driveAt(folder + "/Drive")
        var note = try XCTUnwrap(
            DriveMover.send(source, to: folder + "/Drive/Films/Film.mkv", drive: mount, move: true, stop: LockedFlag()) { _ in }.note)
        note.mode = nil
        XCTAssertFalse(note.text.contains("mode"), "and its note is what it always was")
        XCTAssertEqual(MovedNote.parse(note.text, at: note.notePath), note)
        try FileManager.default.removeItem(atPath: source)
        _ = try DriveMover.bringBack(note, from: mount, stop: LockedFlag()) { _ in }
        XCTAssertEqual(try mode(of: source), 0o644)

        // A record that lost its permissions to a version from before they were kept gets them from its note.
        var withMode = note
        withMode.mode = 0o755
        XCTAssertEqual(MovedNote.reconciled([note], with: [withMode]).first?.mode, 0o755)
        XCTAssertEqual(MovedNote.reconciled([withMode], with: [note]).first?.mode, 0o755, "and never loses them to a note without")
    }

    /// Tags, Where from and quarantine are kept on record, not in the note, and are on the file again when it comes back.
    /// A drive that holds them has them on the copy too. Nothing else is kept.
    func testTagsWhereFromAndQuarantineComeBackWithTheFile() throws {
        let source = try file(folder + "/Mac/Films/Film.mkv", bytes: 300_000)
        let tags = try PropertyListSerialization.data(fromPropertyList: ["Red\n6", "Watch later"], format: .binary, options: 0)
        let from = try PropertyListSerialization.data(fromPropertyList: ["https://example.com/film.mkv"], format: .binary, options: 0)
        let quarantine = Data("0083;65000000;Safari;".utf8)
        let kept = [DriveMover.keptAttributes[0]: tags, DriveMover.keptAttributes[1]: from, DriveMover.keptAttributes[2]: quarantine]
        for (name, value) in kept { set(name, value, on: source) }
        set("com.example.other", Data("x".utf8), on: source)

        let mount = driveAt(folder + "/Drive")
        let target = folder + "/Drive/Films/Film.mkv"
        let note = try XCTUnwrap(DriveMover.send(source, to: target, drive: mount, move: true, stop: LockedFlag()) { _ in }.note)
        XCTAssertEqual(note.attributes, kept)
        for (name, value) in kept { XCTAssertEqual(attribute(name, of: target), value, "\(name) is on the copy too") }
        XCTAssertNil(attribute("com.example.other", of: target))
        XCTAssertFalse(note.text.contains("com.apple"), "and the note stays a few lines anyone can read")

        // Through the file records are kept in, and back.
        let store = URL(fileURLWithPath: folder + "/moved.json")
        MovedStore.save(MovedState(files: [note]), to: store)
        let record = try XCTUnwrap(MovedStore.load(from: store)?.files.first)
        XCTAssertEqual(record, note)

        try FileManager.default.removeItem(atPath: source)
        _ = try DriveMover.bringBack(record, from: mount, stop: LockedFlag()) { _ in }
        for (name, value) in kept { XCTAssertEqual(attribute(name, of: source), value, name) }
        XCTAssertNil(attribute("com.example.other", of: source), "another app's own isn't kept")

        // A record is a file anyone can write: no other attribute goes on a file from it.
        var forged = record
        forged.attributes?["com.example.forged"] = Data("x".utf8)
        try FileManager.default.removeItem(atPath: source)
        _ = try DriveMover.bringBack(forged, from: mount, stop: LockedFlag()) { _ in }
        XCTAssertNil(attribute("com.example.forged", of: source))
        XCTAssertEqual(attribute(DriveMover.keptAttributes[0], of: source), tags)
    }

    /// A file with none of them has none on record: the record of an ordinary move is what it was.
    func testAFileWithoutTagsHasNoneOnRecord() throws {
        let source = try file(folder + "/Mac/Films/Film.mkv", bytes: 300_000)
        let note = try XCTUnwrap(
            DriveMover.send(source, to: folder + "/Drive/Films/Film.mkv", drive: driveAt(folder + "/Drive"), move: true, stop: LockedFlag()) { _ in }
                .note)
        XCTAssertNil(note.attributes)
        XCTAssertEqual(note.mode, 0o644)
        XCTAssertEqual(MovedNote.read(at: note.notePath), note, "so its note reads back as the whole record")
    }

    /// On a drive that keeps neither permissions nor attributes, the record is where they are: the file gets them back.
    /// Also says what flushing a finished copy's name costs there.
    func testPermissionsAndTagsComeBackFromADriveThatKeepsNeither() throws {
        guard let base = ProcessInfo.processInfo.environment["HEADROOM_PLAIN_DISK"] else {
            throw XCTSkip("set HEADROOM_PLAIN_DISK to a folder on an exFAT or FAT disk")
        }
        let onDrive = URL(fileURLWithPath: base).resolvingSymlinksInPath().path + "/HeadroomTests-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: onDrive) }
        let source = try file(folder + "/Mac/Films/tool", bytes: 300_000)
        XCTAssertEqual(chmod(source, 0o755), 0)
        let tags = try PropertyListSerialization.data(fromPropertyList: ["Red\n6"], format: .binary, options: 0)
        set(DriveMover.keptAttributes[0], tags, on: source)
        let mount = driveAt(onDrive)
        let target = onDrive + "/Films/tool"
        let connected = try XCTUnwrap(DriveInfo.holding(base))
        XCTAssertTrue(connected.canCreateFile(at: target))
        let note = try XCTUnwrap(DriveMover.send(source, to: target, drive: mount, move: true, stop: LockedFlag()) { _ in }.note)
        XCTAssertEqual(note.mode, 0o755)
        XCTAssertTrue(connected.containsMountedFile(target))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: onDrive + "/Films"), ["tool"], "the copy and nothing beside it")
        try FileManager.default.removeItem(atPath: source)
        _ = try DriveMover.bringBack(note, from: mount, stop: LockedFlag()) { _ in }
        XCTAssertEqual(try mode(of: source), 0o755)
        XCTAssertEqual(attribute(DriveMover.keptAttributes[0], of: source), tags)

        // The flush alone: twenty finished names, each sent to the drive.
        var took: [Double] = []
        for i in 0..<20 {
            let part = try file(onDrive + "/Films/.\(i).hrpart", bytes: 1_000_000)
            try DriveMover.name(part, as: onDrive + "/Films/\(i).bin")
            let began = DispatchTime.now().uptimeNanoseconds
            try FileSync.afterRename(onDrive + "/Films/\(i).bin")
            took.append(Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000)
        }
        print(String(format: "flushing a name: median %.1f ms, most %.1f ms, of 20", took.sorted()[10], took.max() ?? 0))
    }

    // MARK: What a run says when it can't

    func testAFullDiskIsCalledWhatItIs() {
        XCTAssertEqual(DriveMover.fullText(nil), "The drive is full.")
        XCTAssertEqual(DriveMover.fullText(.mac), "This Mac is full.", "bringing a file back fills the Mac, not the drive")
        XCTAssertEqual(
            DriveMover.Failure.noRoom(needed: 12_000_000_000, free: 3_000_000_000, on: .mac).text,
            "Needs \(formatBytes(12_000_000_000)). This Mac has \(formatBytes(3_000_000_000)) free.")
        XCTAssertEqual(
            DriveMover.Failure.noRoom(needed: 12_000_000_000, free: 3_000_000_000).text,
            "Needs \(formatBytes(12_000_000_000)). The drive has \(formatBytes(3_000_000_000)) free.")
    }

    /// A file that can't fit isn't started: the room is looked at before anything is written.
    func testAFileThatCantFitIsntStarted() throws {
        guard let small = ProcessInfo.processInfo.environment["HEADROOM_SMALL_DISK"] else {
            throw XCTSkip("set HEADROOM_SMALL_DISK to a folder on a disk with less than 30 MB free")
        }
        let onDrive = URL(fileURLWithPath: small).resolvingSymlinksInPath().path + "/HeadroomTests-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: onDrive) }
        let source = try file(folder + "/Mac/Films/big.mkv", bytes: 30_000_000)
        XCTAssertThrowsError(try DriveMover.copy(source, to: onDrive + "/Films/big.mkv", stop: LockedFlag()) { _ in }) { error in
            guard case DriveMover.Failure.noRoom(let needed, let free, let source) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(needed, 30_000_000)
            XCTAssertLessThan(free, needed)
            XCTAssertNil(source, "it's the drive that has no room")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: onDrive), "not even its folder was made")
    }

    /// A drive that's unplugged is the reason, whatever the read or the write that failed said.
    func testADriveThatsGoneIsNamed() throws {
        let gone = "/Volumes/HeadroomTests-NoSuchDrive-" + UUID().uuidString.prefix(8)
        let said = DriveMover.Failure.io("Device not configured")
        XCTAssertEqual(DriveMover.failure(said, drive: "Spare", at: gone + "/Films/a.mkv"), .driveMissing("Spare"))
        XCTAssertEqual(DriveMover.Failure.driveMissing("Spare").text, "Spare isn't connected.")
        XCTAssertEqual(
            DriveMover.failure(DriveMover.Failure.stopped, drive: "Spare", at: gone + "/Films/a.mkv"), .stopped, "stopping it is still that")
        XCTAssertEqual(DriveMover.failure(said, drive: "Spare", at: folder + "/Drive/a.mkv"), said, "on a disk that's there, what it said stands")
        XCTAssertEqual(DriveMover.failure(POSIXError(.EIO), drive: "Spare", at: folder + "/Drive/a.mkv").text, POSIXError(.EIO).localizedDescription)

        // Reading a moved file again: its drive unplugged isn't the file missing, and a stop isn't the file changed.
        let source = try file(folder + "/Mac/Films/Film.mkv", bytes: 20_000_000)
        let mount = driveAt(folder + "/Drive")
        let note = try XCTUnwrap(
            DriveMover.send(source, to: folder + "/Drive/Films/Film.mkv", drive: mount, move: true, stop: LockedFlag()) { _ in }.note)
        XCTAssertEqual(DriveMover.verify(note, on: driveAt(gone), stop: LockedFlag()), .driveMissing)
        let stop = LockedFlag()
        XCTAssertEqual(DriveMover.verify(note, on: mount, stop: stop) { _ in stop.value = true }, .stopped)
        XCTAssertEqual(DriveMover.verify(note, on: mount, stop: LockedFlag()), .fine)
    }

    // MARK: Undo, and the drive's listing

    /// Undo puts back every move still waiting in the Trash, so it reselects all of them, not only the last.
    func testUndoReselectsEveryMoveStillInTheTrash() {
        let a = BackupItem(path: "/Users/x/Films/a.mkv", title: "a.mkv", bytes: 10),
            b = BackupItem(path: "/Users/x/Films/b.mkv", title: "b.mkv", bytes: 20)
        let first = BackupItem.joined([], with: [a])
        XCTAssertEqual(BackupItem.joined(first, with: [b]).map(\.path), [a.path, b.path])
        // The same file moved, put back by hand and moved again is there once.
        var again = a
        again.bytes = 11
        XCTAssertEqual(BackupItem.joined([a, b], with: [again]), [b, again])
    }

    /// A folder that wouldn't read leaves the listing short of what's on the drive, and it says so: it isn't kept in place
    /// of what was known.
    func testAListingThatsCutShortSaysSo() throws {
        let top = folder + "/Drive/Backup"
        try FileManager.default.createDirectory(atPath: top + "/Films/Season 1", withIntermediateDirectories: true)
        _ = try file(top + "/Films/a.mkv", bytes: 1000)
        _ = try file(top + "/Films/Season 1/b.mkv", bytes: 2000)
        let whole = try XCTUnwrap(DriveListings.read(top))
        XCTAssertTrue(whole.isWhole)
        XCTAssertEqual(Set(whole.files.keys), ["Films/a.mkv", "Films/Season 1/b.mkv"])

        XCTAssertEqual(chmod(top + "/Films/Season 1", 0), 0)
        defer { chmod(top + "/Films/Season 1", 0o755) }
        let short = try XCTUnwrap(DriveListings.read(top))
        XCTAssertFalse(short.isWhole)
        XCTAssertEqual(Set(short.files.keys), ["Films/a.mkv"], "what could be read is still shown")

        // A folder that isn't there on a disk that is: nothing in it, and that's all of it.
        let none = try XCTUnwrap(DriveListings.read(folder + "/Drive/Nothing here"))
        XCTAssertTrue(none.isWhole)
        XCTAssertEqual(none.files, [:])
        // The same with its drive gone: nothing was read, which isn't the same as nothing being there.
        let unplugged = try XCTUnwrap(DriveListings.read("/Volumes/HeadroomTests-NoSuchDrive-" + UUID().uuidString.prefix(8) + "/Backup"))
        XCTAssertFalse(unplugged.isWhole)
    }
}
