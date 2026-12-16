import CryptoKit
import XCTest

@testable import Headroom

final class DriveRemovalTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("HeadroomDriveRemoval-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let previous = Cleaner.onlyInside
        Cleaner.onlyInside = root.path
        addTeardownBlock { Cleaner.onlyInside = previous }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func fixture(_ name: String, bytes: Int = 1_000_000, seed: UInt8 = 7) throws -> URL {
        let url = root.appendingPathComponent(name)
        var data = Data(count: bytes)
        data.withUnsafeMutableBytes { raw in
            for index in stride(from: 0, to: raw.count, by: 4096) { raw[index] = seed &+ UInt8(truncatingIfNeeded: index / 4096) }
        }
        try data.write(to: url)
        return url
    }

    private func hash(_ url: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
    }

    private func file(
        drive: URL, mac: URL, bytes: UInt64 = 1_000_000, place: PairPlace = .both
    ) -> DriveFile {
        DriveFile(
            path: drive.path, macPath: mac.path, bytes: bytes, place: place, driveName: "Test Drive")
    }

    func testExactMatchPassesWithExpectedHash() throws {
        let drive = try fixture("drive.mkv"), mac = try fixture("mac.mkv")
        XCTAssertEqual(try Data(contentsOf: drive), try Data(contentsOf: mac))
        let stop = LockedFlag()
        XCTAssertNoThrow(try DriveRemoval.check(file(drive: drive, mac: mac), expected: try hash(mac), stop: stop) { _ in })
    }

    func testChangedDriveFailsEvenWhenMacStillMatchesExpected() throws {
        let drive = try fixture("drive.mkv", seed: 9), mac = try fixture("mac.mkv")
        XCTAssertThrowsError(try DriveRemoval.check(file(drive: drive, mac: mac), expected: try hash(mac), stop: LockedFlag()) { _ in })
    }

    func testChangedMacFailsAgainstExpectedHash() throws {
        let drive = try fixture("drive.mkv"), mac = try fixture("mac.mkv")
        let expected = try hash(mac)
        try Data(repeating: 0xD3, count: 1_000_000).write(to: mac, options: .atomic)
        XCTAssertThrowsError(
            try DriveRemoval.check(file(drive: drive, mac: mac), expected: expected, stop: LockedFlag()) { _ in })
    }

    func testAChangeDuringVerificationFails() throws {
        let drive = try fixture("drive.mkv", bytes: 20_000_000), mac = try fixture("mac.mkv", bytes: 20_000_000)
        let expected = try hash(mac)
        var changed = false
        XCTAssertThrowsError(
            try DriveRemoval.check(file(drive: drive, mac: mac, bytes: 20_000_000), expected: expected, stop: LockedFlag()) { _ in
                guard !changed else { return }
                changed = true
                try? Data(repeating: 0xE1, count: 20_000_000).write(to: mac, options: .atomic)
            })
        XCTAssertTrue(changed)
    }

    func testWrongSizeFailsBeforeComparingContents() throws {
        let drive = try fixture("drive.mkv"), mac = try fixture("mac.mkv")
        XCTAssertThrowsError(try DriveRemoval.check(file(drive: drive, mac: mac, bytes: 12), expected: try hash(mac), stop: LockedFlag()) { _ in })
    }

    func testMissingAndNonregularDriveFilesFail() throws {
        let mac = try fixture("mac.mkv")
        let missing = root.appendingPathComponent("missing.mkv")
        XCTAssertThrowsError(try DriveRemoval.check(file(drive: missing, mac: mac), expected: try hash(mac), stop: LockedFlag()) { _ in })
        let directory = root.appendingPathComponent("directory")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        XCTAssertThrowsError(try DriveRemoval.check(file(drive: directory, mac: mac), expected: try hash(mac), stop: LockedFlag()) { _ in })
    }

    func testStopDuringVerificationFails() throws {
        let drive = try fixture("drive.mkv", bytes: 20_000_000), mac = try fixture("mac.mkv", bytes: 20_000_000)
        let stop = LockedFlag()
        XCTAssertThrowsError(
            try DriveRemoval.check(file(drive: drive, mac: mac, bytes: 20_000_000), expected: try hash(mac), stop: stop) { _ in stop.value = true })
        XCTAssertTrue(stop.value)
    }

    func testMovedFileRequiresAValidExpectedHash() throws {
        let drive = try fixture("drive.mkv"), mac = try fixture("mac.mkv")
        let expected = try hash(drive)
        let moved = file(drive: drive, mac: mac, place: .moved)
        XCTAssertNoThrow(try DriveRemoval.check(moved, expected: expected, stop: LockedFlag()) { _ in })
        XCTAssertThrowsError(try DriveRemoval.check(moved, expected: nil, stop: LockedFlag()) { _ in })
        XCTAssertThrowsError(try DriveRemoval.check(moved, expected: "not-a-sha256", stop: LockedFlag()) { _ in })
    }

    func testOnlyDriveCanBeConfirmedWithoutAHash() throws {
        let drive = try fixture("drive.mkv"), mac = root.appendingPathComponent("not-on-mac.mkv")
        XCTAssertNoThrow(try DriveRemoval.check(file(drive: drive, mac: mac, place: .onlyDrive), expected: nil, stop: LockedFlag()) { _ in })
    }
}
