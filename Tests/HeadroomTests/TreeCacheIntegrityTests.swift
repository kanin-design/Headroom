import XCTest

@testable import Headroom

final class TreeCacheIntegrityTests: XCTestCase {
    private let rules = RuleBook(homePath: "/Users/nobody")
    private let facts = VolumeFacts(
        name: "HeadroomIntegrityTest", mountPath: "/Volumes/Fake", capacity: 500_000_000_000, free: 50_000_000_000, isBoot: false)
    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("headroom-cache-integrity-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func disk() -> FakeDisk {
        let disk = FakeDisk()
        _ = disk.file("/Volumes/Fake/one/file.bin", 2_000_000)
        disk.finish()
        return disk
    }

    func testInvalidRootParentIsRejected() {
        let disk = disk()
        disk.tree.nodes[0].parent = 1
        TreeCache.save(disk.tree, for: facts, rules: rules, in: folder)
        XCTAssertNil(TreeCache.load(for: facts, rules: rules, in: folder))
    }

    func testCountedLinkMustPointToFileInItsDirectory() {
        let disk = FakeDisk()
        disk.linked("/Volumes/Fake/one/file.bin", "/Volumes/Fake/two/file.bin", 2_000_000)
        disk.finish()
        guard let first = disk.tree.links.firstIndex(where: { $0.counted && $0.file != 0 }) else {
            return XCTFail("fixture should contain a counted promoted link")
        }
        disk.tree.links[first].dir = 0
        TreeCache.save(disk.tree, for: facts, rules: rules, in: folder)
        XCTAssertNil(TreeCache.load(for: facts, rules: rules, in: folder))
    }

    func testCyclesAndUnreachableNodesAreRejected() {
        let cyclic = disk()
        let leaf = cyclic.node("/Volumes/Fake/one/file.bin")
        cyclic.tree.nodes[Int(leaf)].nextSibling = leaf
        TreeCache.save(cyclic.tree, for: facts, rules: rules, in: folder)
        XCTAssertNil(TreeCache.load(for: facts, rules: rules, in: folder))

        let missing = disk()
        let parent = missing.node("/Volumes/Fake/one")
        missing.tree.nodes[Int(parent)].firstChild = 0
        TreeCache.save(missing.tree, for: facts, rules: rules, in: folder)
        XCTAssertNil(TreeCache.load(for: facts, rules: rules, in: folder))
    }

    func testRestoredSubtreeRangesAndTotalsMatchFreshScan() throws {
        let map = FakeDisk()
        for index in 0..<30 {
            map.linked("/Volumes/Fake/A/file-\(index)", "/Volumes/Fake/B/file-\(index)", UInt64(2_000_000 + index))
            map.file("/Volumes/Fake/A/inside/photo-\(index)", UInt64(9_000_000 + index), modTime: UInt32(100 + index))
        }
        map.finish()
        let tree = map.tree
        TreeCache.save(tree, for: facts, rules: rules, in: folder)
        let cached = try XCTUnwrap(TreeCache.load(for: facts, rules: rules, in: folder))
        XCTAssertEqual(cached.count, tree.count)
        for i in 0..<min(tree.count, cached.count) {
            XCTAssertEqual(cached.totals[i], tree.totals[i])
            XCTAssertEqual(cached.totalFiles[i], tree.totalFiles[i])
            XCTAssertEqual(cached.aliasTotals[i], tree.aliasTotals[i])
            XCTAssertEqual(cached.newest[i], tree.newest[i])
            XCTAssertEqual(cached.dfsIn[i], tree.dfsIn[i])
            XCTAssertEqual(cached.dfsSize[i], tree.dfsSize[i])
        }
    }

    func testPreviousAndCurrentPieceSizesRestoreLargeMaps() throws {
        let map = FakeDisk()
        for i in 0..<24_000 { map.file("/Volumes/Fake/A/clip-\(i)", UInt64(3_000_000 + i)) }
        map.finish()
        XCTAssertGreaterThan(map.tree.count * MemoryLayout<Node>.stride, 1 << 20)
        for format in [TreeCache.Format.v3, .v4] {
            TreeCache.save(map.tree, for: facts, rules: rules, in: folder, format: format)
            let cached = try XCTUnwrap(TreeCache.load(for: facts, rules: rules, in: folder))
            XCTAssertEqual(cached.count, map.tree.count)
            XCTAssertEqual(cached.totals[0], map.tree.totals[0])
            XCTAssertEqual(cached.find(path: "/Volumes/Fake/A/clip-23999"), map.node("/Volumes/Fake/A/clip-23999"))
        }
    }
}
