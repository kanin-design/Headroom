import SQLite3
import XCTest

@testable import Headroom

final class DriveListingStoreTests: XCTestCase {
    private var directory: URL!
    private let drive = "6A1F-UUID"

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("HeadroomDriveListing-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func store() -> DriveListingStore {
        DriveListingStore(drive: drive, directory: directory)
    }

    private func file(_ size: UInt64 = 10, allocated: UInt64? = nil, modified: UInt32 = 7) -> DriveListing.File {
        DriveListing.File(size: size, allocated: allocated ?? size, modified: modified)
    }

    func testNestedAndEmptyFoldersKeepTheirOwnFilesAndDates() throws {
        let rootDate = Date(timeIntervalSince1970: 1_700_000_000)
        let nestedDate = Date(timeIntervalSince1970: 1_700_000_100)
        try store().record(["top.txt": file(1)], under: "", at: rootDate)
        try store().record(["child.txt": file(2)], under: "Films/Season 1", at: nestedDate)
        try store().record([:], under: "empty", at: nestedDate)

        let root = try XCTUnwrap(store().snapshot(under: ""))
        XCTAssertEqual(root.files["top.txt"], file(1))
        XCTAssertEqual(root.files["Films/Season 1/child.txt"], file(2))
        XCTAssertEqual(root.readAt, rootDate)

        let nested = try XCTUnwrap(store().snapshot(under: "Films"))
        XCTAssertEqual(nested.files["Season 1/child.txt"], file(2))
        XCTAssertEqual(nested.readAt, rootDate, "an ancestor observation is inherited")
        let empty = try XCTUnwrap(store().snapshot(under: "empty"))
        XCTAssertTrue(empty.files.isEmpty)
        XCTAssertEqual(empty.readAt, nestedDate)
    }

    func testReplacingFolderRemovesOldDescendantsButKeepsSiblings() throws {
        let before = Date(timeIntervalSince1970: 1_700_000_000)
        let after = Date(timeIntervalSince1970: 1_700_000_500)
        try store().record(["old.txt": file(1), "sub/old.txt": file(2)], under: "Photos", at: before)
        try store().record(["new.txt": file(3)], under: "Photos", at: after)
        try store().record(["sibling.txt": file(4)], under: "Photos 2", at: before)

        let photos = try XCTUnwrap(store().snapshot(under: "Photos"))
        XCTAssertEqual(photos.files, ["new.txt": file(3)])
        XCTAssertEqual(photos.readAt, after)
        let sibling = try XCTUnwrap(store().snapshot(under: "Photos 2"))
        XCTAssertEqual(sibling.files, ["sibling.txt": file(4)])
    }

    func testRefreshingAFormerFileAsAFolderRemovesTheOldFileAndAnyFileAncestor() throws {
        let date = Date(timeIntervalSince1970: 400)
        try store().record(["Films": file(10), "cafe\u{301}": file(20), "Films.txt": file(30)], under: "", at: date)
        try store().record(["clip.mov": file(4)], under: "Films/Season", at: date)
        try store().record([:], under: "café", at: date)
        XCTAssertEqual(store().snapshot(under: "")?.files, ["Films/Season/clip.mov": file(4), "Films.txt": file(30)])
    }

    func testAmbiguousLegacyMountNamesAreKeptButNeverAssignedToAnotherDrive() throws {
        let path = directory.appendingPathComponent("_Volumes_My_Drive.json")
        let old = DriveListing(files: ["private": file(2)], folders: ["": Date(timeIntervalSince1970: 1234)])
        let original = try JSONEncoder().encode(old)
        try original.write(to: path)
        for name in ["/Volumes/My Drive", "/Volumes/My_Drive"] {
            let listing = DriveListingStore(drive: name, directory: directory)
            XCTAssertNil(listing.snapshot(under: ""))
            try listing.record(["new": file(6)], under: "Folder", at: Date())
            XCTAssertNil(listing.snapshot(under: ""))
            XCTAssertEqual(listing.snapshot(under: "Folder")?.files, ["new": file(6)])
        }
        XCTAssertEqual(try Data(contentsOf: path), original)
    }

    func testCorruptSpellingAndNonnumericValuesCannotMasqueradeAsFiles() throws {
        let database = directory.appendingPathComponent(StorageKey.forDrive(drive) + ".sqlite")
        for assignment in ["size = 'invalid'", "allocated = 1.5", "modified = 'absent'", "spelling = 'Other/surprise'"] {
            try store().record(["known": file(UInt64.max, allocated: UInt64.max, modified: UInt32.max)], under: "Films", at: Date())
            XCTAssertEqual(store().snapshot(under: "Films")?.files["known"]?.size, UInt64.max)
            var handle: OpaquePointer?
            XCTAssertEqual(sqlite3_open(database.path, &handle), SQLITE_OK)
            defer { sqlite3_close(handle) }
            let db = try XCTUnwrap(handle)
            XCTAssertEqual(sqlite3_exec(db, "UPDATE files SET " + assignment, nil, nil, nil), SQLITE_OK)
            XCTAssertNil(store().snapshot(under: "Films"), assignment)
        }
    }

    func testSpecialCharactersCaseAndUnicodeArePathSafe() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let decomposed = "cafe\u{301}.txt"
        try store().record(["percent.txt": file(1), decomposed: file(2)], under: "100%", at: date)
        try store().record(["underscore.txt": file(3)], under: "100_", at: date)
        try store().record(["upper.txt": file(4)], under: "Case", at: date)
        try store().record(["lower.txt": file(5)], under: "case", at: date)

        let percent = try XCTUnwrap(store().snapshot(under: "100%"))
        XCTAssertEqual(percent.files["percent.txt"], file(1))
        XCTAssertEqual(percent.files[decomposed], file(2), "original Unicode spelling is retained")
        XCTAssertTrue(percent.files.keys.contains { $0.utf8.elementsEqual(decomposed.utf8) })
        XCTAssertNil(percent.files["underscore.txt"])
        let underscore = try XCTUnwrap(store().snapshot(under: "100_"))
        XCTAssertEqual(underscore.files, ["underscore.txt": file(3)])
        XCTAssertEqual(try XCTUnwrap(store().snapshot(under: "Case")).files, ["upper.txt": file(4)])
        XCTAssertEqual(try XCTUnwrap(store().snapshot(under: "case")).files, ["lower.txt": file(5)])
        XCTAssertEqual(try XCTUnwrap(store().snapshot(under: "100%")).readAt, date)
    }

    func testLegacyJSONMigratesWithoutChangingOriginalBytes() throws {
        let legacyURL = directory.appendingPathComponent("6A1F-UUID.json")
        let oldDate = Date(timeIntervalSince1970: 1_699_999_000)
        let old = DriveListing(
            files: ["old/name.txt": file(9, allocated: 16, modified: 22)],
            folders: ["old": oldDate])
        let bytes = try JSONEncoder().encode(old)
        try bytes.write(to: legacyURL)

        let snapshot = try XCTUnwrap(store().snapshot(under: "old"))
        XCTAssertEqual(snapshot.files, ["name.txt": file(9, allocated: 16, modified: 22)])
        XCTAssertEqual(snapshot.readAt, oldDate)
        XCTAssertEqual(try Data(contentsOf: legacyURL), bytes, "migration is non-destructive")
    }

    func testReadingBrokenLegacyJSONDoesNotCommitAnEmptyMigration() throws {
        let legacy = directory.appendingPathComponent(drive + ".json")
        try Data("{".utf8).write(to: legacy)
        XCTAssertNil(store().snapshot(under: ""))
        let old = DriveListing(files: ["old": file(8)], folders: ["": Date(timeIntervalSince1970: 1234)])
        try JSONEncoder().encode(old).write(to: legacy, options: .atomic)
        XCTAssertEqual(store().snapshot(under: "")?.files, old.files)
    }

    func testALinkInPlaceOfTheDatabaseIsNeverReplacedOrFollowed() throws {
        let target = directory.appendingPathComponent("unrelated")
        let data = Data("user file".utf8)
        try data.write(to: target)
        let database = directory.appendingPathComponent(StorageKey.forDrive(drive) + ".sqlite")
        try FileManager.default.createSymbolicLink(at: database, withDestinationURL: target)
        XCTAssertThrowsError(try store().record(["a": file()], under: "", at: Date()))
        XCTAssertEqual(try Data(contentsOf: target), data)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: database.path), target.path)
    }

    func testMalformedDatabaseIsPreservedAndARealObservationRebuildsIt() throws {
        let old = DriveListing(files: ["old": file(8)], folders: ["": Date(timeIntervalSince1970: 1234)])
        let legacy = directory.appendingPathComponent(drive + ".json")
        try JSONEncoder().encode(old).write(to: legacy)
        let database = directory.appendingPathComponent(StorageKey.forDrive(drive) + ".sqlite")
        let damaged = Data(repeating: 0x55, count: 4096)
        try damaged.write(to: database)
        XCTAssertEqual(store().snapshot(under: "")?.files, old.files)
        XCTAssertEqual(try Data(contentsOf: database), damaged)
        try store().record(["new": file(11)], under: "", at: Date())
        XCTAssertEqual(store().snapshot(under: "")?.files, ["new": file(11)])
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let saved = try XCTUnwrap(files.first { $0.lastPathComponent.contains("unreadable-") })
        XCTAssertEqual(try Data(contentsOf: saved), damaged)
    }

    func testFailedRecordRollsBackTheSubtree() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try store().record(["keep.txt": file(1)], under: "Folder", at: date)

        XCTAssertThrowsError(try store().record(["bad\0name": file(99)], under: "Folder", at: date.addingTimeInterval(1)))
        let after = try XCTUnwrap(store().snapshot(under: "Folder"))
        XCTAssertEqual(after.files, ["keep.txt": file(1)])
        XCTAssertEqual(after.readAt, date)
    }

    func testFullReplacementClearsChildObservationsAndRejectsInvalidPaths() throws {
        let old = Date(timeIntervalSince1970: 400)
        let fresh = old.addingTimeInterval(30)
        try store().record(["old.txt": file()], under: "A/B", at: old)
        try store().record(["A/C/new.txt": file(3)], under: "", at: fresh)
        XCTAssertEqual(store().snapshot(under: "A/B")?.readAt, fresh)
        XCTAssertEqual(store().snapshot(under: "A/B")?.files, [:])
        for path in ["/", "/A", "A//B", "A/", "A/.", "..", "../\u{301}foo", "A/../B", "A\0B"] {
            XCTAssertNil(store().snapshot(under: path))
            XCTAssertThrowsError(try store().record([:], under: path, at: old))
            XCTAssertThrowsError(try store().record([path: file()], under: "", at: old))
        }
        XCTAssertEqual(store().snapshot(under: "")?.files, ["A/C/new.txt": file(3)])
    }

    func testEquivalentSpellingAndCombiningFirstCharacterKeepPathBoundaries() throws {
        let path = "\u{301}one.txt"
        let old = Date(timeIntervalSince1970: 400)
        try store().record(["cafe\u{301}/" + path: file(20)], under: "", at: old)
        XCTAssertEqual(store().snapshot(under: "café")?.files, [path: file(20)])
        try store().record(["new": file(10)], under: "café", at: old)
        XCTAssertEqual(store().snapshot(under: "cafe\u{301}")?.files, ["new": file(10)])
    }

    func testSimilarMountPathsAndConcurrentUpdates() throws {
        let a = DriveListingStore(drive: "/Volumes/My Drive", directory: directory)
        let b = DriveListingStore(drive: "/Volumes/My_Drive", directory: directory)
        let date = Date(timeIntervalSince1970: 400)
        try a.record([:], under: "", at: date)
        try b.record(["other": file()], under: "", at: date)
        let info = file(40)
        DispatchQueue.concurrentPerform(iterations: 8) { index in
            do { try a.record(["file": info], under: "Part \(index)", at: date) } catch { XCTFail("sibling write failed \(error)") }
        }
        XCTAssertEqual(try XCTUnwrap(a.snapshot(under: "")).files.count, 8)
        XCTAssertEqual(b.snapshot(under: "")?.files, ["other": file()])
    }
}
