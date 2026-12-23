import XCTest

@testable import Headroom

/// Two disks with one name: each has its own saved map, history and list of big files, and files written before disks
/// were told apart go to the first disk that saves under the name.
final class DiskFilesTests: XCTestCase {
    private var folder: URL!
    private let rules = RuleBook(homePath: "/Users/nobody")
    private let first = "11111111-AAAA-4AAA-8AAA-AAAAAAAAAAAA"
    private let second = "22222222-BBBB-4BBB-8BBB-BBBBBBBBBBBB"

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("headroom-diskfiles-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func facts(_ id: String?, free: UInt64 = 50_000_000_000) -> VolumeFacts {
        VolumeFacts(name: "Untitled", mountPath: "/Volumes/Fake", capacity: 500_000_000_000, free: free, isBoot: false, id: id)
    }

    /// A disk named Untitled with this many films of 60 MB and up.
    private func disk(films: Int, id: String?) -> FakeDisk {
        let disk = FakeDisk()
        for n in 0..<films { _ = disk.file("/Volumes/Fake/Films/film \(n).mkv", 60_000_000 + UInt64(n)) }
        disk.finish()
        disk.tree.volumeName = "Untitled"
        disk.tree.volumeID = id
        return disk
    }

    private func names() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    private func record() throws -> [String: String] {
        try JSONDecoder().decode([String: String].self, from: Data(contentsOf: DiskFiles.recordURL(in: folder)))
    }

    // MARK: Whose name it is

    func testTheFirstDiskToSaveHasTheName() throws {
        XCTAssertEqual(DiskFiles.name(for: "Untitled", id: first, in: folder), "Untitled", "nobody's yet")
        XCTAssertEqual(DiskFiles.name(for: "Untitled", id: second, in: folder), "Untitled")
        XCTAssertFalse(FileManager.default.fileExists(atPath: DiskFiles.recordURL(in: folder).path), "asking writes nothing")

        DiskFiles.claim("Untitled", id: first, in: folder)
        XCTAssertEqual(try record(), ["Untitled": first])
        XCTAssertEqual(DiskFiles.name(for: "Untitled", id: first, in: folder), "Untitled")
        XCTAssertEqual(DiskFiles.name(for: "Untitled", id: second, in: folder), "Untitled-22222222")

        DiskFiles.claim("Untitled", id: second, in: folder)
        XCTAssertEqual(try record(), ["Untitled": first, "Untitled-22222222": second], "the plain name stays the first one's")
        DiskFiles.claim("My Disk (2)", id: second, in: folder)
        XCTAssertEqual(try record(), ["Untitled": first, "Untitled-22222222": second, "My_Disk__2_": second], "another name is free")
        XCTAssertEqual(DiskFiles.name(for: "My Disk (2)", id: first, in: folder), "My_Disk__2_-11111111")
    }

    func testADiskWithNoIDIsFiledUnderItsName() throws {
        DiskFiles.claim("Untitled", id: nil, in: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: DiskFiles.recordURL(in: folder).path), "it can't have a name to itself")
        DiskFiles.claim("Untitled", id: first, in: folder)
        XCTAssertEqual(DiskFiles.name(for: "Untitled", id: nil, in: folder), "Untitled", "as every disk was filed before")
    }

    func testADamagedRecordIsNoRecord() throws {
        try Data("not a record".utf8).write(to: DiskFiles.recordURL(in: folder))
        XCTAssertEqual(DiskFiles.name(for: "Untitled", id: second, in: folder), "Untitled")
        DiskFiles.claim("Untitled", id: second, in: folder)
        XCTAssertEqual(try record(), ["Untitled": second])
    }

    // MARK: The saved map

    func testEachDiskOfOneNameHasItsOwnSavedMap() throws {
        let one = disk(films: 3, id: first), two = disk(films: 1, id: second)
        TreeCache.save(one.tree, for: facts(first), rules: rules, in: folder)
        let own = try XCTUnwrap(TreeCache.load(for: facts(first), rules: rules, in: folder))
        XCTAssertEqual(own.count, one.tree.count)
        XCTAssertEqual(own.volumeID, first)
        XCTAssertNil(TreeCache.load(for: facts(second), rules: rules, in: folder), "the other disk's map isn't this one's")

        TreeCache.save(two.tree, for: facts(second), rules: rules, in: folder)
        XCTAssertEqual(TreeCache.load(for: facts(second), rules: rules, in: folder)?.count, two.tree.count)
        XCTAssertEqual(TreeCache.load(for: facts(first), rules: rules, in: folder)?.count, one.tree.count, "and the first one's is still there")
        XCTAssertEqual(names(), ["disks.json", "last-Untitled-22222222.scan", "last-Untitled.scan"])
    }

    // MARK: The history

    func testEachDiskOfOneNameHasItsOwnHistory() throws {
        let one = disk(films: 3, id: first), two = disk(films: 1, id: second)
        _ = History.record(tree: one.tree, facts: facts(first, free: 50_000_000_000), in: folder)
        _ = History.record(tree: one.tree, facts: facts(first, free: 49_000_000_000), in: folder)
        _ = History.record(tree: two.tree, facts: facts(second, free: 7_000_000_000), in: folder)

        XCTAssertEqual(History.points(for: facts(first), in: folder).map(\.free), [50_000_000_000, 49_000_000_000])
        XCTAssertEqual(History.points(for: facts(second), in: folder).map(\.free), [7_000_000_000])

        let soon = Date().addingTimeInterval(120)
        let ofFirst = try XCTUnwrap(History.snapshot(forVolume: "Untitled", id: first, olderThan: 0, isLast: true, before: soon, in: folder))
        let ofSecond = try XCTUnwrap(History.snapshot(forVolume: "Untitled", id: second, olderThan: 0, isLast: true, before: soon, in: folder))
        XCTAssertEqual(ofFirst.free, 49_000_000_000)
        XCTAssertEqual(ofSecond.free, 7_000_000_000, "compared with its own last scan, not the other disk's")
        XCTAssertTrue(names().contains("history-Untitled-22222222"))
        XCTAssertTrue(names().contains("points-Untitled-22222222.json"))
    }

    // MARK: Files from before

    func testFilesFromBeforeGoToTheFirstDiskThatSaves() throws {
        // Written as every build before this one wrote them: under the name alone, with no record.
        let before = disk(films: 2, id: nil)
        _ = History.record(tree: before.tree, facts: facts(nil, free: 60_000_000_000), in: folder)
        TreeCache.save(before.tree, for: facts(nil), rules: rules, in: folder)
        XCTAssertFalse(names().contains("disks.json"))
        let had = names()

        // Whichever disk of that name is shown reads them as its own.
        XCTAssertEqual(History.points(for: facts(first), in: folder).count, 1)
        XCTAssertEqual(TreeCache.load(for: facts(first), rules: rules, in: folder)?.count, before.tree.count)
        XCTAssertEqual(TreeCache.load(for: facts(second), rules: rules, in: folder)?.count, before.tree.count)
        XCTAssertEqual(names(), had, "reading renames nothing and writes nothing")

        // The first to save has them from then on.
        let one = disk(films: 3, id: first)
        _ = History.record(tree: one.tree, facts: facts(first, free: 50_000_000_000), in: folder)
        XCTAssertEqual(try record(), ["Untitled": first])
        XCTAssertEqual(History.points(for: facts(first), in: folder).map(\.free), [60_000_000_000, 50_000_000_000], "its history goes on")
        XCTAssertEqual(History.points(for: facts(second), in: folder), [])
        XCTAssertNil(TreeCache.load(for: facts(second), rules: rules, in: folder))
        XCTAssertNotNil(TreeCache.load(for: facts(first), rules: rules, in: folder))
        for name in had { XCTAssertTrue(names().contains(name), "\(name) keeps its name") }
    }

    // MARK: Disks you've had plugged in

    func testAForgottenDiskIsBackOnceItsConnected() {
        let films = VolumeFacts(name: "Films", mountPath: "/Volumes/Films", capacity: 1, free: 1, isBoot: false, id: first)
        let spare = VolumeFacts(name: "Spare", mountPath: "/Volumes/Spare", capacity: 1, free: 1, isBoot: false, id: second)
        KnownDisks.note([films, spare], in: folder)
        // Plex's own disk was never plugged in here, and is forgotten by its name.
        KnownDisks.forget(["Films", "Plex"], in: folder)
        XCTAssertEqual(KnownDisks.names(in: folder), ["Spare"])
        XCTAssertEqual(KnownDisks.forgotten(in: folder), ["Films", "Plex"])
        KnownDisks.note([films], in: folder)
        XCTAssertEqual(KnownDisks.names(in: folder).sorted(), ["Films", "Spare"])
        XCTAssertEqual(KnownDisks.forgotten(in: folder), ["Plex"])
    }

    func testDisksAreRememberedByName() throws {
        func volume(_ name: String, _ id: String?, boot: Bool = false) -> VolumeFacts {
            VolumeFacts(name: name, mountPath: boot ? "/" : "/Volumes/" + name, capacity: 1, free: 1, isBoot: boot, id: id)
        }
        // As versions up to 0.0.12 left it, with the disk's big files in it.
        let old = #"{"disk":"Films","files":{"film.mkv":60000000},"readAt":0}"#
        try Data(old.utf8).write(to: folder.appendingPathComponent("index-Films.json"))
        let disks = [volume("Startup", "0", boot: true), volume("Untitled", first), volume("Untitled", second), volume("Films", nil)]
        KnownDisks.note(disks, in: folder)
        XCTAssertEqual(KnownDisks.names(in: folder).sorted(), ["Films", "Untitled", "Untitled"])
        XCTAssertEqual(names(), ["disks.json", "index-Films.json", "index-Untitled-22222222.json", "index-Untitled.json"])
        XCTAssertFalse(try String(contentsOf: folder.appendingPathComponent("index-Films.json"), encoding: .utf8).contains("film.mkv"))
    }

    func testSameNameAndIDPrefixDoNotShareMaps() throws {
        let third = "22222222-CCCC-4CCC-8CCC-CCCCCCCCCCCC"
        DiskFiles.claim("Untitled", id: first, in: folder)
        let a = disk(films: 3, id: second)
        let b = disk(films: 9, id: third)
        TreeCache.save(a.tree, for: facts(second), rules: rules, in: folder)
        XCTAssertNil(TreeCache.load(for: facts(third), rules: rules, in: folder))
        TreeCache.save(b.tree, for: facts(third), rules: rules, in: folder)
        XCTAssertEqual(TreeCache.load(for: facts(second), rules: rules, in: folder)?.count, a.tree.count)
        XCTAssertEqual(TreeCache.load(for: facts(third), rules: rules, in: folder)?.count, b.tree.count)
        try FileManager.default.removeItem(at: DiskFiles.recordURL(in: folder))
        TreeCache.save(a.tree, for: facts(second), rules: rules, in: folder)
        try FileManager.default.removeItem(at: DiskFiles.recordURL(in: folder))
        XCTAssertNil(TreeCache.load(for: facts(first), rules: rules, in: folder), "a missing owner record cannot relabel a map")
    }
}
