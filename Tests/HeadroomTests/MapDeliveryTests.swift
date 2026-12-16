import XCTest

@testable import Headroom

final class MapDeliveryTests: XCTestCase {
    func testSlowCachedMapCannotReplaceFreshScan() {
        var maps = MapDelivery()
        let cached = maps.begin()
        let fresh = maps.begin()
        XCTAssertFalse(maps.accept(cached))
        XCTAssertTrue(maps.isPending)
        XCTAssertTrue(maps.accept(fresh))
        XCTAssertFalse(maps.isPending)
        XCTAssertFalse(maps.accept(fresh))
        XCTAssertFalse(maps.accept(cached))
    }

    func testChangesOfVolumeOrAccessCancelThePendingMap() {
        var maps = MapDelivery()
        let stale = maps.begin()
        maps.cancel()
        XCTAssertFalse(maps.accept(stale))
        let current = maps.begin()
        XCTAssertFalse(maps.accept(stale))
        XCTAssertTrue(maps.accept(current))
    }

    func testIdenticallyNamedReplacementAtTheSamePathIsADifferentDisk() {
        let original = VolumeFacts(name: "Fake", mountPath: "/Volumes/Fake", capacity: 100, free: 20, isBoot: false, id: "A")
        var replacement = original
        replacement.id = "B"
        let disk = FakeDisk()
        disk.tree.volumeID = "A"
        XCTAssertFalse(replacement.isSameVolume(as: original))
        XCTAssertTrue(original.owns(disk.tree))
        XCTAssertFalse(replacement.owns(disk.tree))
        replacement.id = nil
        XCTAssertFalse(replacement.isSameVolume(as: original))
    }

    func testFailedDiskIsNotImmediatelyScannedAgain() {
        let boot = VolumeFacts(name: "Startup", mountPath: "/", capacity: 100, free: 20, isBoot: true)
        let disk = VolumeFacts(name: "Backup", mountPath: "/Volumes/Backup", capacity: 100, free: 20, isBoot: false, id: "A")
        var replacement = disk
        replacement.id = "B"
        let volumes = [boot, disk]
        XCTAssertEqual(AppModel.nextDisk(in: volumes, current: "/", attempted: [], stale: { _ in true })?.id, disk.id)
        XCTAssertNil(AppModel.nextDisk(in: volumes, current: disk.mountPath, attempted: [], stale: { _ in true }))
        XCTAssertNil(AppModel.nextDisk(in: volumes, current: "/", attempted: [disk], stale: { _ in true }))
        XCTAssertNil(AppModel.nextDisk(in: volumes, current: "/", attempted: [], stale: { _ in false }))
        XCTAssertEqual(AppModel.nextDisk(in: [replacement], current: "/", attempted: [disk], stale: { _ in true })?.id, replacement.id)
    }
}
