import XCTest

@testable import Headroom

/// Repeatable release timings without scanning a real disk. The fixture, caches and drive listing are disposable.
/// HEADROOM_SYNTHETIC_BENCH=1 swift test -c release --filter SyntheticBench
final class SyntheticBench: XCTestCase {
    private func time(_ label: String, runs: Int = 9, _ operation: () throws -> UInt64) rethrows {
        let expected = try operation()
        var samples: [Double] = []
        for _ in 0..<runs {
            let start = DispatchTime.now().uptimeNanoseconds
            let value = try operation()
            samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
            XCTAssertEqual(value, expected)
        }
        samples.sort()
        print(String(format: "BENCH %@ %.4f %.4f %.4f (%llu)", label, samples[runs / 2], samples[0], samples[runs - 1], expected))
    }

    func testSyntheticWorkloads() throws {
        guard ProcessInfo.processInfo.environment["HEADROOM_SYNTHETIC_BENCH"] == "1" else { throw XCTSkip("set HEADROOM_SYNTHETIC_BENCH=1 to time") }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let previous = DriveListings.folder
        DriveListings.folder = scratch
        defer {
            DriveListings.folder = previous
            try? FileManager.default.removeItem(at: scratch)
        }

        let disk = FakeDisk()
        let tree = disk.tree
        let root = "/Volumes/Fake"
        let writer = try XCTUnwrap(SmallFileWriter(volume: "Fake", refreshing: nil, in: scratch))
        let lane = writer.lane()
        var folders: [UInt32] = []
        var files: [String: DriveListing.File] = [:]
        for group in 0..<128 {
            let here = root + "/Source/Part \(group)"
            let there = root + "/Copies/Part \(group)"
            for i in 0..<128 {
                let name = "Episode \(i).mkv"
                let size = 20_000_000 + UInt64(group * 128 + i) * 2048
                disk.linked(here + "/" + name, there + "/" + name, size, clone: i.isMultiple(of: 2))
                files["Source/Part \(group)/" + name] = DriveListing.File(size: size, allocated: size, modified: UInt32(i))
                files["Copies/Part \(group)/" + name] = DriveListing.File(size: size, allocated: size, modified: UInt32(i))
            }
            let folder = disk.node(here)
            folders.append(folder)
            for i in 0..<512 {
                disk.file(here + "/Photo-\(i).png", UInt64((group * 512 + i) * 7919 % 4_000_000 + 2_000_000))
            }
            for i in 0..<4096 {
                var name = i.isMultiple(of: 17) ? "README-\(i).md" : "package-\(i).json"
                name.withUTF8 { bytes in
                    if let p = bytes.baseAddress { lane.add(p, bytes.count, UInt64(i) * 100) }
                }
            }
            lane.close(folder, was: 0)
        }
        lane.flush()
        disk.finish()
        let catalogue = try XCTUnwrap(writer.finish(tree))
        print("BENCH nodes \(tree.count), links \(tree.links.count), small \(catalogue.files), listing \(files.count)")
        time("other-copies-128") { folders.reduce(0) { $0 &+ Accounting.otherCopies(of: [$1], in: tree).bytes } }
        time("reclaim-128") { folders.reduce(0) { $0 &+ Accounting.reclaimable([$1], in: tree) } }
        time("story-128") { folders.reduce(0) { $0 &+ Accounting.story($1, in: tree).sharedOut } }
        time("search-absent") { UInt64(Search.run("not-present", in: tree).count) }
        time("search-one") { UInt64(Search.run("photo", in: tree).count) }
        time("search-extension") { UInt64(Search.run(".png", in: tree).count) }
        time("search-in-folder") { UInt64(Search.run("photo", in: tree, within: folders[0]).count) }
        time("search-scoped-words") { UInt64(Search.run("source episode .mkv", in: tree, within: folders[0]).count) }
        time("search-words") { UInt64(Search.run("source episode .mkv", in: tree).count) }
        let hits = Search.run("photo", in: tree)
        XCTAssertEqual(hits.count, 65_536)
        XCTAssertEqual(Search.bytes(of: hits, in: tree), hits.reduce(0) { $0 &+ tree.totals[Int($1)] })
        time("search-bytes") { Search.bytes(of: hits, in: tree) }
        try time("small-files") { UInt64(try XCTUnwrap(catalogue.search("readme", in: tree, stop: StopFlag())).count) }
        let facts = VolumeFacts(name: "Fake", mountPath: root, capacity: 1 << 40, free: 1 << 39, isBoot: false)
        let rules = RuleBook(homePath: "/Users/benchmark")
        time("save-map") {
            TreeCache.save(tree, for: facts, rules: rules, in: scratch)
            return UInt64(tree.count)
        }
        let size = try TreeCache.url(for: facts, in: scratch).resourceValues(forKeys: [.fileSizeKey]).fileSize
        print("MAP bytes \(try XCTUnwrap(size))")
        try time("load-map") { UInt64(try XCTUnwrap(TreeCache.load(for: facts, rules: rules, in: scratch)).count) }
        let subtree = "Source/Part 17"
        let entries = DriveListing(files: files).files(under: subtree)
        time("replace-drive", runs: 5) {
            DriveListings.record("Drive", folder: "", files: files)
            return UInt64(files.count)
        }
        try time("read-drive", runs: 5) { UInt64(try XCTUnwrap(DriveListings.snapshot("Drive", under: "")).files.count) }
        time("update-folder") {
            DriveListings.record("Drive", folder: subtree, files: entries)
            return UInt64(entries.count)
        }
        try time("read-folder") { UInt64(try XCTUnwrap(DriveListings.snapshot("Drive", under: subtree)).files.count) }
        XCTAssertEqual(entries.count, 128)
        XCTAssertEqual(DriveListings.snapshot("Drive", under: subtree)?.files, entries)
        XCTAssertEqual(DriveListings.snapshot("Drive", under: "")?.files, files)
    }
}
