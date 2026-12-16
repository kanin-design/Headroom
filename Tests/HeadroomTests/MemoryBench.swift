import Darwin
import XCTest

@testable import Headroom

/// Opt-in process measurements. Run each method in a fresh release test process for an independent peak.
/// HEADROOM_MEMORY_BENCH=1 swift test -c release --filter MemoryBench.testLateDifferences
final class MemoryBench: XCTestCase {
    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["HEADROOM_MEMORY_BENCH"] == "1" else {
            throw XCTSkip("set HEADROOM_MEMORY_BENCH=1 to measure memory")
        }
    }

    private func memory(_ phase: String) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        XCTAssertEqual(result, KERN_SUCCESS)
        print("FOOTPRINT \(phase) \(info.phys_footprint) \(info.ledger_phys_footprint_peak)")
    }

    /// A late difference forces a whole 4 MiB piece to be compared. The final two files match exactly.
    func testLateDifferences() throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let size: UInt64 = 6 << 20
        var files: [Duplicates.File] = []
        for index in 0..<36 {
            let url = scratch.appendingPathComponent("clip-\(index)")
            try Data().write(to: url)
            let out = try FileHandle(forWritingTo: url)
            try out.truncate(atOffset: size)
            try out.seek(toOffset: 2 << 20)
            try out.write(contentsOf: Data([UInt8(min(index, 34))]))
            try out.close()
            files.append(.init(node: UInt32(index + 1), path: url.path, modTime: 0))
        }
        memory("before-duplicates")
        let result = Duplicates.split(files, stop: LockedFlag(), progress: Duplicates.Progress(groupsTotal: 1))
        memory("after-duplicates")
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.nodes, [35, 36])
        XCTAssertEqual(result.first?.size, size)
    }

    /// One worker reads all the entries in a wide directory. Returning its table should not require another copy.
    func testFlatDrive() throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let count = 32_768
        let prefix = scratch.path + "/clip-"
        for index in 0..<count {
            let fd = open(prefix + String(index), O_CREAT | O_EXCL | O_WRONLY, 0o600)
            guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
            close(fd)
        }
        memory("before-flat")
        let start = DispatchTime.now().uptimeNanoseconds
        let read = try XCTUnwrap(DriveListings.read(scratch.path))
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        memory("after-flat")
        print("FLAT ns \(elapsed)")
        XCTAssertTrue(read.isWhole)
        XCTAssertEqual(read.files.count, count)
        for i in 0..<count where read.files["clip-" + String(i)]?.size != 0 {
            XCTFail("unexpected listing entry at \(i)")
            return
        }
    }

    /// One large offline backup folder with matching Mac and drive entries.
    func testOfflinePair() throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let old = DriveListings.folder
        DriveListings.folder = scratch
        defer {
            DriveListings.folder = old
            try? FileManager.default.removeItem(at: scratch)
        }
        let root = scratch.path + "/Mac"
        let mac = root + "/Films"
        let disk = FakeDisk(capacity: 3_000_000_000_000, root: root)
        var listing: [String: DriveListing.File] = [:]
        for i in 0..<65_536 {
            let rel = "Season \(i / 128)/Clip \(i).mov"
            let size = UInt64(4_000_000 + i)
            disk.file(mac + "/" + rel, size)
            listing[rel] = DriveListing.File(size: size, allocated: size, modified: 0)
        }
        disk.finish()
        let drive = DriveInfo(
            name: "Demo", mountPath: scratch.path, uuid: "Demo", fileSystem: "apfs",
            capacity: 3_000_000_000_000, free: 0, isInternal: false, isReadOnly: false, isBoot: false)
        DriveListings.record("Demo", folder: "Films", files: listing)
        listing = [:]
        memory("before-pair")
        let start = DispatchTime.now().uptimeNanoseconds
        let pair = try XCTUnwrap(
            PairPicture.build(
                real: disk.tree, macFolder: disk.node(mac), macPath: mac, drivePath: scratch.path + "/Films", driveName: "Demo",
                notes: [], ghosts: false, online: false, listingDrive: drive))
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        memory("after-pair")
        print("PAIR ns \(elapsed)")
        XCTAssertEqual(pair.counts[.both]?.files, 65_536)
        XCTAssertEqual(pair.driveBytes, pair.macBytes)
    }

    /// A large finished tree while an edit changes a few pages of a private copy.
    func testMapCopy() {
        let tree = DiskTree()
        let count = 524_317
        tree.count = count
        let stats = tree.roomForPackedStats(rowCount: 2, nodes: count)
        stats.rows[DiskTree.statStride] = 47
        for i in 0..<count {
            tree.nodes[i].bytes = UInt64(i)
            tree.totals[i] = UInt64(i)
            tree.totalFiles[i] = 1
            tree.dfsIn[i] = UInt32(i)
            tree.dfsSize[i] = 1
            tree.aliasTotals[i] = UInt64(i)
            tree.newest[i] = UInt32(i)
            stats.index[i] = 1
        }
        memory("before-copy")
        let start = DispatchTime.now().uptimeNanoseconds
        let copy = tree.copy()
        for i in [0, count / 2, count - 1] {
            copy.nodes[i].bytes = 0
            copy.totals[i] = 0
            copy.changeableStatRow(UInt32(i))[0] = 9
        }
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        memory("after-copy")
        print("COPY ns \(elapsed)")
        for i in [0, count / 2, count - 1] {
            XCTAssertEqual(tree.nodes[i].bytes, UInt64(i))
            XCTAssertEqual(tree.totals[i], UInt64(i))
            XCTAssertEqual(tree.statRow(i)[0], 47)
            XCTAssertEqual(copy.statRow(i)[0], 9)
            XCTAssertEqual(copy.newest[i], UInt32(i))
        }
    }

    func testLargeSearch() {
        let tree = DiskTree()
        let count = 1_000_000
        tree.count = count
        var matches = Array(UInt32(0)..<UInt32(count))
        for i in 0..<count { tree.totals[i] = UInt64(i &* 7_919 % 50_000) * 16_384 }
        memory("before-sort")
        let start = DispatchTime.now().uptimeNanoseconds
        Search.sortBySize(&matches, in: tree)
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        memory("after-sort")
        print("SORT ns \(elapsed)")
        for i in 1..<matches.count {
            let a = matches[i - 1], b = matches[i]
            let x = tree.totals[Int(a)], y = tree.totals[Int(b)]
            if !(x > y || (x == y && a < b)) {
                XCTFail("incorrect size or tie order at \(i)")
                return
            }
        }
        XCTAssertEqual(matches.count, count)
    }

    /// A high-cardinality map stresses the overlap between old statistics and newly packed rows.
    func testDistinctStatistics() {
        let tree = DiskTree()
        let count = 524_288
        tree.count = count
        for i in 0..<count { tree.statTable[i * DiskTree.statStride] = UInt32(i + 1) }
        memory("before-packing")
        let start = DispatchTime.now().uptimeNanoseconds
        tree.compactStats()
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        memory("after-packing")
        print("PACK ns \(elapsed)")
        for i in 0..<count where tree.statRow(i)[0] != UInt32(i + 1) {
            XCTFail("incorrect row at \(i)")
            return
        }
        XCTAssertEqual(tree.packedStats?.rowCount, count + 1)
    }
}
