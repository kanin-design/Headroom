import XCTest

@testable import Headroom

final class SavedJSONTests: XCTestCase {
    private var folder: URL!
    private var url: URL { folder.appendingPathComponent("records.json") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("HeadroomRecords-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        Saves.flush()
        try FileManager.default.removeItem(at: folder)
    }

    func testAQueuedSaveAndQuitKeepTheLatestValue() throws {
        let store = SavedJSON<[Int]>(url)
        var changes: [Int] = []
        for i in 0..<42 {
            changes.append(i)
            store.save(changes)
        }
        changes.removeAll()
        Saves.flush()
        XCTAssertEqual(try JSONDecoder().decode([Int].self, from: Data(contentsOf: url)), Array(0..<42))
    }

    func testCacheWritesDoNotRetainASnapshotForEveryChange() throws {
        struct Snapshot: Encodable, Sendable {
            let value: Int
            let started: DispatchSemaphore
            let resume: DispatchSemaphore
            let unnecessary: DispatchSemaphore
            func encode(to encoder: Encoder) throws {
                if value == 0 {
                    started.signal()
                    _ = resume.wait(timeout: .now() + 10)
                } else if value < 100 {
                    unnecessary.signal()
                }
                var container = encoder.singleValueContainer()
                try container.encode(value)
            }
        }
        let writer = Saves.Latest()
        let started = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0), unnecessary = DispatchSemaphore(value: 0)
        func send(_ value: Int) {
            writer.writeCache(Snapshot(value: value, started: started, resume: resume, unnecessary: unnecessary), to: url)
        }
        send(0)
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        for i in 1...100 { send(i) }
        resume.signal()
        Saves.flush()
        XCTAssertEqual(unnecessary.wait(timeout: .now()), .timedOut)
        XCTAssertEqual(try JSONDecoder().decode(Int.self, from: Data(contentsOf: url)), 100)
    }

    func testBusyDirectoryKeepsTheLatestQueuedKeeperChoice() throws {
        let store = SavedJSON<[String]>(url)
        XCTAssertTrue(store.saveNow(["/first"]))
        let fd = open(folder.path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { return XCTFail("Cannot open the test directory") }
        defer { close(fd) }
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        store.save(["/second"])
        Saves.flush()
        store.save(["/last"])
        Saves.flush()
        let others = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("records-conflict-") }
        XCTAssertEqual(others.count, 1)
        let recovery = try XCTUnwrap(others.first)
        XCTAssertEqual(try JSONDecoder().decode([String].self, from: Data(contentsOf: url)), ["/first"])
        XCTAssertEqual(try JSONDecoder().decode([String].self, from: Data(contentsOf: recovery)), ["/last"])
    }

    func testBadReadDoesNotAuthoriseALaterBlindReplace() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        let store = SavedJSON<[String]>(url)
        XCTAssertNil(store.load())
        try FileManager.default.removeItem(at: url)
        try JSONEncoder().encode(["/original"]).write(to: url)
        XCTAssertFalse(store.saveNow(["/blind"]))
        XCTAssertEqual(store.load(), ["/original"])
        XCTAssertTrue(store.saveNow(["/original", "/new"]))
    }

    func testUnreadableRecordsAreLeftAloneWhileAnotherWindowHoldsTheLock() throws {
        let bad = Data("bad json".utf8)
        try bad.write(to: url)
        let fd = open(folder.path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { return XCTFail("Cannot open the test directory") }
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        let store = SavedJSON<[String]>(url)
        XCTAssertNil(store.load())
        XCTAssertEqual(close(fd), 0)
        XCTAssertEqual(try Data(contentsOf: url), bad)
        XCTAssertNil(store.load())
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("records-unreadable.json")), bad)
    }

    func testQueuedConflictingEditsKeepBothWindowsAndOnlyTheLatestRecovery() throws {
        let first = SavedJSON<[Int]>(url), second = SavedJSON<[Int]>(url)
        XCTAssertNil(first.load())
        XCTAssertNil(second.load())
        first.save([1])
        Saves.flush()
        second.save([7])
        Saves.flush()
        for i in 8...100 { second.save([i]) }
        Saves.flush()
        XCTAssertEqual(first.load(), [1])
        let conflicts = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("records-conflict-") }
        XCTAssertEqual(conflicts.count, 1)
        let conflict = try XCTUnwrap(conflicts.first)
        XCTAssertEqual(try JSONDecoder().decode([Int].self, from: Data(contentsOf: conflict)), [100])
        XCTAssertEqual(second.load(), [1])
        second.save([1, 100])
        Saves.flush()
        XCTAssertEqual(first.load(), [1, 100])
    }

    func testASecondProcessCannotEraseNewerMoveRecords() throws {
        let first = SavedJSON<[String]>(url), second = SavedJSON<[String]>(url)
        XCTAssertNil(first.load())
        XCTAssertNil(second.load())
        XCTAssertTrue(first.saveNow(["first"]))
        XCTAssertFalse(second.saveNow(["second"]))
        XCTAssertFalse(second.saveNow(["retry"]))
        XCTAssertEqual(second.load(), ["first"])
        XCTAssertTrue(second.saveNow(["first", "second"]))
        XCTAssertFalse(first.saveNow(["stale"]))
        XCTAssertEqual(first.load(), ["first", "second"])
        try FileManager.default.removeItem(at: url)
        XCTAssertFalse(first.saveNow(["deleted"]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testADurableSaveRefusesABusyDirectoryAndCanRetry() throws {
        let store = SavedJSON<[String]>(url)
        XCTAssertTrue(store.saveNow(["before"]))
        let fd = open(folder.path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { return XCTFail("Cannot open the test directory") }
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        XCTAssertFalse(store.saveNow(["during"]))
        XCTAssertEqual(close(fd), 0)
        XCTAssertEqual(store.load(), ["before"])
        XCTAssertTrue(store.saveNow(["after"]))
    }

    func testAnUnreadableReplacementIsKeptBeforeSavingAgain() throws {
        let store = SavedJSON<[String]>(url)
        XCTAssertTrue(store.saveNow(["first"]))
        for broken in ["{", "second corrupt record"] {
            try Data(broken.utf8).write(to: url, options: .atomic)
            XCTAssertTrue(store.saveNow(["last"]))
            XCTAssertEqual(store.load(), ["last"])
        }
        let preserved = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("records-unreadable") }
        XCTAssertEqual(try Set(preserved.map { try String(contentsOf: $0, encoding: .utf8) }), ["{", "second corrupt record"])
    }

    func testMoveRecordCannotOverwriteADirectoryOrFollowALink() throws {
        let file = folder.appendingPathComponent("unrelated")
        try Data("keep".utf8).write(to: file)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        XCTAssertFalse(MovedStore.save(MovedState(), to: url))
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: file)
        XCTAssertFalse(MovedStore.save(MovedState(), to: url))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "keep")
    }

    func testInvalidNewRecordsDoNotReplaceGoodRecords() {
        let store = SavedJSON<[Int]>(url) { $0.allSatisfy { $0 >= 0 } }
        XCTAssertTrue(store.saveNow([1]))
        XCTAssertFalse(store.saveNow([-1]))
        XCTAssertEqual(store.load(), [1])
    }
}
