import XCTest

@testable import Headroom

/// Files under 1 MB aren't on the map, so the scan writes their names to a catalogue of their own. A search has to find
/// every one of them, and none of what's on the map, and a refresh has to come out with what reading everything gives.
final class SmallFilesTests: XCTestCase {
    private var root = ""
    private var caches: URL!
    private let megabyte = 1 << 20

    override func setUpWithError() throws {
        root = (NSTemporaryDirectory() as NSString).appendingPathComponent("headroom-small-" + UUID().uuidString)
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        // The journal names folders by their real paths, with /private.
        if let real = realpath(root, nil) {
            root = String(cString: real)
            free(real)
        }
        caches = URL(fileURLWithPath: root + "-caches")
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        for at in 0..<12 {
            try write("folder-\(at)/small-\(at).txt", bytes: 4096)
            try write("folder-\(at)/inner/deeper/Notes-\(at).md", bytes: 8192 * (at + 1))
            try write("folder-\(at)/inner/big.bin", bytes: 2 * megabyte)
        }
        try write("empty/nothing.txt", bytes: 0)
        try write("letters/Blåbær.txt", bytes: 4096)
        // The same letter stored the other way: an a with its ring after it.
        try write("letters/Bla\u{30A}bær-decomposed.txt", bytes: 4096)
        try write("letters/README.md", bytes: 12_000)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: root)
        try? FileManager.default.removeItem(at: caches)
    }

    private func write(_ path: String, bytes: Int) throws {
        let full = root + "/" + path
        try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        var data = Data(count: bytes)
        data.withUnsafeMutableBytes { if bytes > 0 { arc4random_buf($0.baseAddress!, bytes) } }
        try data.write(to: URL(fileURLWithPath: full))
    }

    private func newScan() -> DiskScan {
        let facts = VolumeFacts(name: "Test", mountPath: root, capacity: 1 << 40, free: 1 << 39, isBoot: false)
        return DiskScan(facts: facts, rules: RuleBook(homePath: NSHomeDirectory()), fullAccess: false)
    }

    /// Everything read, with a catalogue written as it goes.
    private func fullRead(journal: Bool = false) throws -> (DiskTree, SmallFileCatalogue) {
        let scan = newScan()
        if journal { scan.place = ChangeJournal.now(for: root) }
        let writer = try XCTUnwrap(SmallFileWriter(volume: "Test", refreshing: nil, in: caches))
        scan.scanner.smallFiles = writer
        scan.run(mode: .full, threads: 4)
        let catalogue = try XCTUnwrap(writer.finish(scan.tree))
        return (scan.tree, catalogue)
    }

    private func search(_ text: String, _ catalogue: SmallFileCatalogue, _ tree: DiskTree) throws -> SmallFileResults {
        try XCTUnwrap(catalogue.search(text, in: tree, stop: StopFlag()))
    }

    /// Every small file the search lists, by path, with its size.
    private func listed(_ found: SmallFileResults, _ tree: DiskTree) -> [String: UInt64] {
        var out: [String: UInt64] = [:]
        for file in found.top { out[(tree.path(file.folder) ?? "?") + "/" + file.name] = file.bytes }
        return out
    }

    /// What's on the disk under 1 MB, by `lstat`, as the scan counts it.
    private func smallOnDisk() -> [String: UInt64] {
        var out: [String: UInt64] = [:]
        for path in FileManager.default.subpaths(atPath: root) ?? [] {
            var info = stat()
            guard lstat(root + "/" + path, &info) == 0, info.st_mode & S_IFMT != S_IFDIR else { continue }
            let allocated = UInt64(info.st_blocks) * 512
            if allocated < SmallFiles.limit { out[root + "/" + path] = ((allocated + 1023) >> 10) << 10 }
        }
        return out
    }

    func testEverySmallFileIsFoundAndNothingOnTheMap() throws {
        let (tree, catalogue) = try fullRead()
        let expected = smallOnDisk()
        XCTAssertEqual(Int(catalogue.files), expected.count)
        XCTAssertLessThan(expected.count, SmallFiles.shown, "few enough to list them all")
        // Every name has a dot in it.
        let found = try search("\".\"", catalogue, tree)
        XCTAssertEqual(found.count, expected.count)
        XCTAssertEqual(listed(found, tree), expected)
        XCTAssertEqual(try search("big.bin", catalogue, tree).count, 0, "a file of 1 MB or more is on the map instead")
        XCTAssertEqual(Search.run("big.bin", in: tree).count, 12)
    }

    func testTheBiggestComeFirst() throws {
        let (tree, catalogue) = try fullRead()
        let found = try search("notes", catalogue, tree)
        XCTAssertEqual(found.count, 12)
        XCTAssertEqual(found.top.map(\.bytes), found.top.map(\.bytes).sorted(by: >))
        XCTAssertEqual(found.top.first?.name, "Notes-11.md")
        XCTAssertEqual(found.top.first.flatMap { tree.path($0.folder) }, root + "/folder-11/inner/deeper")
    }

    func testASearchInAFolderFindsOnlyWhatsInIt() throws {
        let (tree, catalogue) = try fullRead()
        let folder = try XCTUnwrap(tree.find(path: root + "/folder-3"))
        let deeper = try XCTUnwrap(tree.find(path: root + "/folder-3/inner/deeper"))
        // On the map: what's inside, not the folder itself.
        XCTAssertEqual(Search.run("big.bin", in: tree, within: folder).compactMap(tree.path), [root + "/folder-3/inner/big.bin"])
        XCTAssertEqual(Search.run("folder-3", in: tree, within: folder), [])
        XCTAssertEqual(Search.run("folder-3", in: tree).count, 1)
        // Small files: in the folder and in the folders inside it.
        let found = try XCTUnwrap(catalogue.search("\".\"", in: tree, within: folder, stop: StopFlag()))
        XCTAssertEqual(Set(listed(found, tree).keys), [root + "/folder-3/small-3.txt", root + "/folder-3/inner/deeper/Notes-3.md"])
        let inner = try XCTUnwrap(catalogue.search("\".\"", in: tree, within: deeper, stop: StopFlag()))
        XCTAssertEqual(inner.top.map(\.name), ["Notes-3.md"])
        XCTAssertEqual(inner.top.first?.folderPath, tree.path(deeper).map(PathMath.visible))
        XCTAssertEqual(inner.top.first?.onScreen, deeper)
    }

    func testCapitalsMatchBeyondAToZ() throws {
        let (tree, catalogue) = try fullRead()
        XCTAssertEqual(try search("BLÅBÆR", catalogue, tree).count, 2, "both ways of storing å")
        XCTAssertEqual(try search("readme", catalogue, tree).count, 1)
        XCTAssertEqual(try search("small-1", catalogue, tree).count, 3, "small-1, small-10 and small-11")
        XCTAssertEqual(try search("blæbær", catalogue, tree).count, 0)
    }

    /// The search looks at sixteen bytes at once and then checks each place the text could start, so it has to find
    /// exactly what checking every name finds: names of every length, both cases, other letters, the catalogue's end.
    func testTheSearchFindsWhatCheckingEveryNameFinds() throws {
        // Matched as bytes, an a with its ring stored after it holds an a; as text, it doesn't.
        try FileManager.default.removeItem(atPath: root + "/letters")
        let letters = ["a", "A", "b", "B", ".", "_", "0", "é", "Ø", "-"]
        var seed: UInt64 = 7
        func next(_ n: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(n))
        }
        for folder in 0..<30 {
            try FileManager.default.createDirectory(atPath: root + "/mixed/\(folder)", withIntermediateDirectories: true)
            for _ in 0...next(60) {
                let name = (0...next(40)).map { _ in letters[next(letters.count)] }.joined()
                // Not . or .., nor what a listing leaves out though the scan reads it: ._ files.
                if name.allSatisfy({ $0 == "." }) || name.hasPrefix("._") { continue }
                // Sizes apart, so a size read for the wrong name shows.
                try write("mixed/\(folder)/\(name)", bytes: 4096 * next(8))
            }
        }
        // Most folders have no letter beyond A to Z, and are passed over for such text: one that has, far into its names, is
        // still read.
        for at in 0..<20 { try write("plain/plain-name-\(at).txt", bytes: 4096) }
        try write("plain/zebra-ø.txt", bytes: 4096)
        let (tree, catalogue) = try fullRead()
        let onDisk = smallOnDisk()
        let texts = [
            "a", "B", ".", "_", "0", "é", "ø", "-", "ab", "Ba", "a.", "._", "aa", "bb", "a_b", "abab", "aba.b", "øa", "aaaa", "b0",
            "small", "notes-1", "md", "\".\"", "\"._\"", ".b", ".a .b", "a b", "mixed a", "mixed b .a", "1 a", "plain ø", "ø .txt",
            "\"a b\" 0", "1 2 a", "0 0 0", "mixed 0", "mixed 0 1",
        ]
        // The folders above a file, by name, as the map has them: the folder read is one name, its whole path.
        func folders(above path: String) -> [String] {
            let inside = (path as NSString).deletingLastPathComponent.dropFirst(root.count).split(separator: "/").map(String.init)
            return [root] + inside
        }
        for text in texts {
            let query = SearchQuery(text)
            let expected = onDisk.filter {
                SearchOracle.finds(query, name: ($0.key as NSString).lastPathComponent, above: folders(above: $0.key)) && !query.isEmpty
            }
            let found = try search(text, catalogue, tree)
            XCTAssertEqual(found.count, expected.count, text)
            let shown = listed(found, tree)
            XCTAssertEqual(shown.count, min(expected.count, SmallFiles.shown), text)
            XCTAssertTrue(shown.allSatisfy { expected[$0.key] == $0.value }, text)
        }
    }

    /// Typing on looks only among what the last search found: it has to come out with what searching everything does.
    func testTypingOnFindsWhatSearchingEverythingFinds() throws {
        for at in 0..<40 { try write("typed/Package-\(at).json", bytes: 4096 * (1 + at % 5)) }
        try write("typed/package.json.bak", bytes: 4096)
        try write("typed/pack.txt", bytes: 4096)
        let (tree, catalogue) = try fullRead()
        var earlier: SmallFileResults?
        for text in ["pa", "pac", "pack", "package", "package-1", "package-1.", "PACKAGE-1.JSON"] {
            let narrowed = try XCTUnwrap(catalogue.search(text, in: tree, after: earlier, stop: StopFlag()))
            let full = try search(text, catalogue, tree)
            XCTAssertEqual(narrowed.count, full.count, text)
            XCTAssertEqual(narrowed.top.map(\.name), full.top.map(\.name), text)
            XCTAssertEqual(narrowed.top.map(\.bytes), full.top.map(\.bytes), text)
            earlier = narrowed
        }
        // Shorter text, another folder, or text with other letters: everything is searched again.
        let fewer = try XCTUnwrap(catalogue.search("pa", in: tree, after: earlier, stop: StopFlag()))
        XCTAssertEqual(fewer.count, try search("pa", catalogue, tree).count)
        let folder = try XCTUnwrap(tree.find(path: root + "/typed"))
        let inFolder = try XCTUnwrap(catalogue.search("package-1", in: tree, within: folder, after: earlier, stop: StopFlag()))
        XCTAssertEqual(inFolder.count, 11)
        let wide = try XCTUnwrap(catalogue.search("bla", in: tree, stop: StopFlag()))
        XCTAssertEqual(try XCTUnwrap(catalogue.search("blå", in: tree, after: wide, stop: StopFlag())).count, 2)
        // What's trashed since the last search isn't found by the next.
        let pack = try XCTUnwrap(catalogue.search("pack", in: tree, stop: StopFlag()))
        tree.remove(folder)
        XCTAssertEqual(try XCTUnwrap(catalogue.search("package", in: tree, after: pack, stop: StopFlag())).count, 0)
    }

    /// Several words and endings: each name with the folders above it, and typing on, come out as searching everything.
    func testSeveralWordsLookInTheFoldersAboveTooAndTypeOn() throws {
        for at in 0..<6 {
            try write("Breaking Bad/Season \(at)/S0\(at)E01 - Pilot.srt", bytes: 4096 * (at + 1))
            try write("Breaking Bad/Season \(at)/Breaking.Bad.S0\(at)E02.nfo", bytes: 4096)
        }
        try write("Other/E01 notes.txt", bytes: 4096)
        let (tree, catalogue) = try fullRead()
        XCTAssertEqual(Set(try search("breaking e01", catalogue, tree).top.map(\.name)), Set((0..<6).map { "S0\($0)E01 - Pilot.srt" }))
        XCTAssertEqual(try search("breaking", catalogue, tree).count, 6, "a word in a folder's name alone doesn't list what's in it")
        // Every word in the folders: the name has to hold one of them, and each is counted once.
        XCTAssertEqual(try search("season breaking", catalogue, tree).count, 6)
        XCTAssertEqual(try search(".srt .nfo", catalogue, tree).count, 12)
        XCTAssertEqual(try search(".srt pilot season", catalogue, tree).count, 6)
        var earlier: SmallFileResults?
        let typed = [
            "bre", "breaking", "breaking e", "breaking e0", "breaking e01", "breaking e01 s0", "breaking e01 s03", ".s", ".srt", ".srt b", ".srt bad",
        ]
        for text in typed {
            let narrowed = try XCTUnwrap(catalogue.search(text, in: tree, after: earlier, stop: StopFlag()))
            let full = try search(text, catalogue, tree)
            XCTAssertEqual(narrowed.count, full.count, text)
            XCTAssertEqual(narrowed.top.map(\.name), full.top.map(\.name), text)
            earlier = narrowed
        }
        // Listed files carry their date when the search is listed by date, and only then: it's a question to the disk for each.
        let dated = try XCTUnwrap(catalogue.search(".srt", in: tree, dates: true, stop: StopFlag()))
        XCTAssertFalse(dated.top.isEmpty)
        XCTAssertTrue(dated.top.allSatisfy { $0.modified > 0 })
        XCTAssertEqual(dated.top.map(\.name), try search(".srt", catalogue, tree).top.map(\.name), "the same files, in the same order")
        XCTAssertTrue(try search(".srt", catalogue, tree).top.allSatisfy { $0.modified == 0 })
        let narrowedDated = try XCTUnwrap(catalogue.search(".srt b", in: tree, after: dated, dates: true, stop: StopFlag()))
        XCTAssertTrue(narrowedDated.top.allSatisfy { $0.modified > 0 }, "a search that narrows an earlier one reads them too")
    }

    func testTypingOnNarrowsTheMapsSearch() throws {
        let (tree, _) = try fullRead()
        let earlier = Search.run("folder", in: tree)
        for text in ["folder-1", "FOLDER-1", "older-1"] {
            XCTAssertEqual(Search.narrow(earlier, to: text, in: tree), Search.run(text, in: tree), text)
        }
        XCTAssertTrue(Search.narrows("package", from: "pack"))
        XCTAssertTrue(Search.narrows("PACKAGE", from: "ack"))
        XCTAssertFalse(Search.narrows("pack", from: "package"))
        XCTAssertFalse(Search.narrows("blå", from: "bla"), "å can be one letter, with no a in its bytes")
        XCTAssertTrue(Search.narrows("blåbær", from: "blå"))
    }

    func testOnlyMostAreListedButAllAreCounted() throws {
        for at in 0..<200 { try write("many/file-\(at).log", bytes: 4096 * (1 + at % 7)) }
        let (tree, catalogue) = try fullRead()
        let found = try search(".log", catalogue, tree)
        XCTAssertEqual(found.count, 200)
        XCTAssertEqual(found.top.count, SmallFiles.shown)
        let sizes = (0..<200).map { UInt64(4096 * (1 + $0 % 7)) }
        XCTAssertEqual(found.top.map(\.bytes), Array(sizes.sorted(by: >).prefix(SmallFiles.shown)), "the biggest")
    }

    func testAFolderOfManyLongNamesIsWrittenWhole() throws {
        // Over a megabyte of names in one folder: written on its own, and the room it took given back for the rest.
        let long = String(repeating: "x", count: 240)
        try FileManager.default.createDirectory(atPath: root + "/many", withIntermediateDirectories: true)
        for at in 0..<5000 { FileManager.default.createFile(atPath: root + "/many/\(long)-\(at).dat", contents: nil) }
        let (tree, catalogue) = try fullRead()
        XCTAssertEqual(Int(catalogue.files), smallOnDisk().count)
        XCTAssertEqual(try search(".dat", catalogue, tree).count, 5000)
        XCTAssertEqual(try search("x-4999.dat", catalogue, tree).top.map(\.name), [long + "-4999.dat"])
        XCTAssertEqual(try search("notes", catalogue, tree).count, 12)
        XCTAssertEqual(try search("small-", catalogue, tree).count, 12)
    }

    func testWhatsTrashedIsNotFound() throws {
        let (tree, catalogue) = try fullRead()
        let folder = try XCTUnwrap(tree.find(path: root + "/folder-3"))
        tree.remove(folder)
        let found = try search("\".\"", catalogue, tree)
        XCTAssertEqual(found.count, smallOnDisk().count - 2)
        XCTAssertFalse(listed(found, tree).keys.contains { $0.hasPrefix(root + "/folder-3/") })
    }

    func testACatalogueIsOnlyUsedWithItsMap() throws {
        let (tree, catalogue) = try fullRead()
        XCTAssertNotNil(SmallFileCatalogue.load(volume: "Test", for: tree, in: caches))
        let (other, _) = try fullRead()
        XCTAssertFalse(catalogue.matches(other), "another read of the same disk numbers its folders its own way")
        XCTAssertNil(SmallFileCatalogue.load(volume: "Test", for: tree, in: caches), "the newer catalogue is for the newer map")
        XCTAssertNotNil(SmallFileCatalogue.load(volume: "Test", for: other, in: caches))
        // What the first one mapped is still there to search, until it's let go of.
        XCTAssertEqual(try search("notes", catalogue, tree).count, 12)
    }

    func testAStoppedSearchSaysSo() throws {
        let (tree, catalogue) = try fullRead()
        let stop = StopFlag()
        stop.set()
        XCTAssertNil(catalogue.search("notes", in: tree, stop: stop))
    }

    func testAnAbandonedScanLeavesTheLastCatalogue() throws {
        let (tree, _) = try fullRead()
        let writer = try XCTUnwrap(SmallFileWriter(volume: "Test", refreshing: nil, in: caches))
        writer.abandon()
        XCTAssertNotNil(SmallFileCatalogue.load(volume: "Test", for: tree, in: caches))
        let left = try FileManager.default.contentsOfDirectory(atPath: caches.path)
        XCTAssertEqual(Set(left), ["small-Test.names", "small-Test.index"])
    }

    func testRemovingTakesEveryDisksCatalogue() throws {
        _ = try fullRead()
        SmallFiles.removeAll(in: caches)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: caches.path), [])
    }

    func testAnOlderWriterCannotEraseANewerWritersStagingFile() throws {
        let (tree, _) = try fullRead()
        let first = try XCTUnwrap(SmallFileWriter(volume: "Test", refreshing: nil, in: caches))
        let next = try XCTUnwrap(SmallFileWriter(volume: "Test", refreshing: nil, in: caches))
        first.abandon()
        XCTAssertNotNil(next.finish(tree))
    }

    func testDisablingSearchWhileWritingLeavesNoCatalogueOrUnrelatedDamage() throws {
        let (tree, _) = try fullRead()
        let writer = try XCTUnwrap(SmallFileWriter(volume: "Test", refreshing: nil, in: caches))
        let folder = caches.appendingPathComponent("small-other.names")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data([1]).write(to: caches.appendingPathComponent("small-document.txt"))
        SmallFiles.removeAll(in: caches)
        XCTAssertNil(writer.finish(tree))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: caches.path)), ["small-document.txt", "small-other.names"])
    }

    func testSameNameAndScanTimeOnDifferentVolumesDoNotShareACatalogue() throws {
        let (tree, _) = try fullRead()
        tree.volumeID = "first-Disk"
        let first = try XCTUnwrap(SmallFileWriter(volume: "Test", volumeID: tree.volumeID, refreshing: nil, in: caches))
        let original = try XCTUnwrap(first.finish(tree))
        tree.volumeID = "another-Disk"
        XCTAssertFalse(original.matches(tree))
        XCTAssertNil(SmallFileCatalogue.load(volume: "Test", for: tree, in: caches))
        let second = try XCTUnwrap(SmallFileWriter(volume: "Test", volumeID: tree.volumeID, refreshing: nil, in: caches))
        XCTAssertNotNil(second.finish(tree))
        tree.volumeID = "first-Disk"
        XCTAssertEqual(SmallFileCatalogue.load(volume: "Test", for: tree, in: caches)?.storeID, original.storeID)
    }

    func testOutOfRangeIndexCountsAreRejectedWithoutTrapping() throws {
        let (tree, _) = try fullRead()
        let file = SmallFiles.indexURL("Test", in: caches)
        let data = try Data(contentsOf: file)
        for offset in [16, 32, 40] {
            var damaged = data
            damaged.replaceSubrange(offset..<(offset + 8), with: Array(repeating: UInt8.max, count: 8))
            try damaged.write(to: file, options: .atomic)
            XCTAssertNil(SmallFileCatalogue.load(volume: "Test", for: tree, in: caches))
        }
    }

    // MARK: Refreshing

    /// Everything as if it was made days ago, so a refresh copies it rather than reading it for being new.
    private func ageEverything() {
        let old = Int(Date().timeIntervalSince1970) - 3 * 86_400
        for path in (FileManager.default.subpaths(atPath: root) ?? []).map({ root + "/" + $0 }) {
            var list = attrlist()
            list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
            list.commonattr = attrgroup_t(ATTR_CMN_MODTIME) | attrgroup_t(ATTR_CMN_ADDEDTIME)
            var times = [timespec](repeating: timespec(tv_sec: old, tv_nsec: 0), count: 2)
            _ = times.withUnsafeMutableBytes { setattrlist(path, &list, $0.baseAddress, $0.count, UInt32(FSOPT_NOFOLLOW)) }
        }
        Thread.sleep(forTimeInterval: 1.1)
    }

    /// A map and its catalogue, the changes, then a refresh of both, as the app does it.
    private func refresh(
        waitingFor folders: Set<String>, newNames: Bool = false, after change: () throws -> Void
    ) throws -> (DiskTree, SmallFileCatalogue, DiskScan) {
        ageEverything()
        let (map, base) = try fullRead(journal: true)
        let place = try XCTUnwrap(map.journal)
        let watcher = try XCTUnwrap(ChangeJournal.Watcher(from: place, roots: ChangeJournal.roots(of: map)))
        XCTAssertTrue(watcher.waitForHistory(timeout: 10))
        try change()
        let taken = try watcher.take(from: place, waitingFor: folders)
        watcher.stop()
        let scan = newScan()
        XCTAssertTrue(scan.refresh(from: map, changes: taken.changes, place: taken.next))
        // Names that can't be added to: the map's catalogue still has them mapped, so its blocks are copied from there.
        if newNames { try FileManager.default.removeItem(at: SmallFiles.namesURL("Test", in: caches)) }
        let writer = try XCTUnwrap(SmallFileWriter(volume: "Test", refreshing: base, in: caches))
        scan.scanner.smallFiles = writer
        scan.run(mode: .full, threads: 4)
        XCTAssertFalse(scan.surprised)
        return (scan.tree, try XCTUnwrap(writer.finish(scan.tree)), scan)
    }

    func testARefreshFindsWhatReadingEverythingFinds() throws {
        let fm = FileManager.default
        let names = SmallFiles.namesURL("Test", in: caches).path
        var before = 0
        let (tree, catalogue, scan) = try refresh(waitingFor: [root, root + "/folder-1", root + "/folder-7/inner/deeper"]) {
            before = (try? fm.attributesOfItem(atPath: names)[.size] as? Int) ?? 0
            try write("folder-1/fresh-note.txt", bytes: 4096)
            try fm.removeItem(atPath: root + "/folder-3")
            try fm.moveItem(atPath: root + "/folder-4", toPath: root + "/folder-4-renamed")
            try write("folder-7/inner/deeper/Notes-7.md", bytes: 100 * 1024)
        }
        XCTAssertLessThan(scan.foldersToRead, tree.count / 2, "most of the map was copied")
        let after = (try? fm.attributesOfItem(atPath: names)[.size] as? Int) ?? 0
        XCTAssertGreaterThan(after, before, "the folders read again were added to the names")
        XCTAssertLessThan(after, 2 * before, "and the rest kept theirs")
        let refreshed = listed(try search("\".\"", catalogue, tree), tree)
        XCTAssertEqual(refreshed, smallOnDisk())
        XCTAssertEqual(Int(catalogue.files), refreshed.count, "the folders it kept are counted too")
        XCTAssertEqual(refreshed[root + "/folder-7/inner/deeper/Notes-7.md"], 100 * 1024)
        XCTAssertNotNil(refreshed[root + "/folder-4-renamed/small-4.txt"])
        let (read, full) = try fullRead()
        XCTAssertEqual(listed(try search("\".\"", full, read), read), refreshed)
    }

    func testARefreshThatStartsNewNamesCopiesTheBlocksItKeeps() throws {
        let (tree, catalogue, _) = try refresh(waitingFor: [root + "/folder-2", root + "/folder-5"], newNames: true) {
            try write("folder-2/another.txt", bytes: 8192)
            try FileManager.default.removeItem(atPath: root + "/folder-5/small-5.txt")
        }
        let refreshed = listed(try search("\".\"", catalogue, tree), tree)
        XCTAssertEqual(refreshed, smallOnDisk())
        XCTAssertEqual(Int(catalogue.files), refreshed.count)
        let (read, full) = try fullRead()
        XCTAssertEqual(listed(try search("\".\"", full, read), read), refreshed)
    }

    func testAFolderReadAgainWithNothingNewKeepsItsBlock() throws {
        // A folder with linked files in it is read again by every refresh.
        try write("linked/one.txt", bytes: 4096)
        try FileManager.default.linkItem(atPath: root + "/linked/one.txt", toPath: root + "/linked/two.txt")
        let names = SmallFiles.namesURL("Test", in: caches).path
        var before = 0
        let (tree, catalogue, _) = try refresh(waitingFor: [root + "/folder-1"]) {
            before = (try? FileManager.default.attributesOfItem(atPath: names)[.size] as? Int) ?? 0
            try write("folder-1/new.txt", bytes: 4096)
        }
        let after = (try? FileManager.default.attributesOfItem(atPath: names)[.size] as? Int) ?? 0
        // folder-1's new block: its two names and their sizes, and nothing for the linked folder.
        XCTAssertEqual(after - before, (8 + 2 * 2 + "small-1.txt".utf8.count + 1 + "new.txt".utf8.count + 1 + 7) & ~7)
        XCTAssertEqual(try search("two.txt", catalogue, tree).count, 1)
        XCTAssertEqual(listed(try search("\".\"", catalogue, tree), tree), smallOnDisk())
    }
}
