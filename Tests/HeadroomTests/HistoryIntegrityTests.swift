import XCTest

@testable import Headroom

final class HistoryIntegrityTests: XCTestCase {
    func testSnapshotSkipsTruncatedNewestRecord() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("history-integrity-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("history-Disk", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var truncated = Data(repeating: 0, count: 16)
        var truncatedCount: UInt32 = 1
        withUnsafeBytes(of: &truncatedCount) { truncated.append(contentsOf: $0) }
        try truncated.write(to: folder.appendingPathComponent("200.snap"))
        var old = Data()
        var timestamp = 100.0, free: UInt64 = 42, count: UInt32 = 0
        withUnsafeBytes(of: &timestamp) { old.append(contentsOf: $0) }
        withUnsafeBytes(of: &free) { old.append(contentsOf: $0) }
        withUnsafeBytes(of: &count) { old.append(contentsOf: $0) }
        try old.write(to: folder.appendingPathComponent("100.snap"))

        let snapshot = try XCTUnwrap(
            History.snapshot(forVolume: "Disk", id: nil, olderThan: 0, isLast: true, before: Date(timeIntervalSince1970: 300), in: root))
        XCTAssertEqual(snapshot.date.timeIntervalSince1970, 100)
        XCTAssertEqual(snapshot.free, 42)
    }

    func testSnapshotRejectsInvalidTimestampAndTruncatedTable() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("history-integrity-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("history-Disk", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var data = Data()
        var timestamp = Double.nan, free: UInt64 = 1, count: UInt32 = 1
        withUnsafeBytes(of: &timestamp) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &free) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &count) { data.append(contentsOf: $0) }
        try data.write(to: folder.appendingPathComponent("100.snap"))
        XCTAssertNil(History.snapshot(forVolume: "Disk", id: nil, olderThan: 0, isLast: true, before: Date(timeIntervalSince1970: 300), in: root))
    }
}
