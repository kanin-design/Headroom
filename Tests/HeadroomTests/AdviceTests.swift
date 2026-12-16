import XCTest

@testable import Headroom

final class AccountingTests: XCTestCase {
    func testAFileWithAnotherPathFreesNothing() {
        let disk = FakeDisk()
        disk.linked("/Volumes/Fake/Media/TV/Show/ep1.mkv", "/Volumes/Fake/Downloads/Show.S01/ep1.mkv", 5_000_000_000)
        disk.finish()
        let media = disk.node("/Volumes/Fake/Media/TV/Show")
        let effect = Accounting.effect(of: [media], except: [], in: disk.tree)
        XCTAssertEqual(effect.paper, 5_000_000_000)
        XCTAssertEqual(effect.total, 0)
    }

    func testBothCopiesTogetherFreeItOnce() {
        let disk = FakeDisk()
        disk.linked("/Volumes/Fake/Media/TV/Show/ep1.mkv", "/Volumes/Fake/Downloads/Show.S01/ep1.mkv", 5_000_000_000)
        disk.finish()
        let effect = Accounting.effect(
            of: [disk.node("/Volumes/Fake/Media/TV/Show"), disk.node("/Volumes/Fake/Downloads/Show.S01")], except: [], in: disk.tree)
        XCTAssertEqual(effect.total, 5_000_000_000)
    }

    func testWhatsTakenBackDoesntCount() {
        let disk = FakeDisk()
        disk.file("/Volumes/Fake/Mixed/go.mov", 3_000_000_000)
        disk.file("/Volumes/Fake/Mixed/keep.mov", 1_000_000_000)
        disk.finish()
        let effect = Accounting.effect(of: [disk.node("/Volumes/Fake/Mixed")], except: [disk.node("/Volumes/Fake/Mixed/keep.mov")], in: disk.tree)
        XCTAssertEqual(effect.total, 3_000_000_000)
    }

    func testAFolderAndWhatsInItCountOnce() {
        let disk = FakeDisk()
        disk.file("/Volumes/Fake/A/b/c.bin", 2_000_000_000)
        disk.finish()
        let effect = Accounting.effect(of: [disk.node("/Volumes/Fake/A"), disk.node("/Volumes/Fake/A/b")], except: [], in: disk.tree)
        XCTAssertEqual(effect.total, 2_000_000_000)
    }

    func testOtherCopiesFindTheSmallestFolder() {
        let disk = FakeDisk()
        disk.linked("/Volumes/Fake/Media/Show/ep1.mkv", "/Volumes/Fake/Downloads/Torrents/Show.S01/ep1.mkv", 5_000_000_000)
        disk.linked("/Volumes/Fake/Media/Show/ep2.mkv", "/Volumes/Fake/Downloads/Torrents/Show.S01/ep2.mkv", 5_000_000_000)
        disk.file("/Volumes/Fake/Downloads/Torrents/Other/thing.zip", 40_000_000_000)
        disk.finish()
        let found = Accounting.otherCopies(of: [disk.node("/Volumes/Fake/Media/Show")], in: disk.tree)
        XCTAssertEqual(found.bytes, 10_000_000_000)
        XCTAssertEqual(found.folders, [disk.node("/Volumes/Fake/Downloads/Torrents/Show.S01")])
    }

    func testASingleFileTorrentIsTheFileNotItsFolder() {
        let disk = FakeDisk()
        disk.linked("/Volumes/Fake/Movies/Film (2020)/Film.mkv", "/Volumes/Fake/Seeding/Film.mkv", 5_000_000_000)
        disk.file("/Volumes/Fake/Seeding/Someone Elses Thing.mkv", 40_000_000_000, kind: .video)
        disk.finish()
        let found = Accounting.otherCopies(of: [disk.node("/Volumes/Fake/Movies/Film (2020)")], in: disk.tree)
        XCTAssertEqual(found.folders, [disk.node("/Volumes/Fake/Seeding/Film.mkv")])
    }

    func testAFolderWithOtherThingsInItIsNeverTheOtherCopy() {
        let disk = FakeDisk()
        disk.linked("/Volumes/Fake/Shows/A/e1.mkv", "/Volumes/Fake/Pile/e1.mkv", 5_000_000_000)
        disk.linked("/Volumes/Fake/Shows/B/e1.mkv", "/Volumes/Fake/Pile/other.mkv", 5_000_000_000)
        disk.finish()
        let found = Accounting.otherCopies(of: [disk.node("/Volumes/Fake/Shows/A")], in: disk.tree)
        XCTAssertFalse(found.folders.contains(disk.node("/Volumes/Fake/Pile")))
        XCTAssertEqual(found.folders, [disk.node("/Volumes/Fake/Pile/e1.mkv")])
    }

    func testAFolderThatsOnlyTheCopyIsNamedAsOneThing() {
        let disk = FakeDisk()
        disk.linked("/Volumes/Fake/TV/Show/Season 1/e1.mkv", "/Volumes/Fake/Pile/Show.S01/Season 1/e1.mkv", 5_000_000_000)
        disk.linked("/Volumes/Fake/TV/Show/Season 2/e1.mkv", "/Volumes/Fake/Pile/Show.S01/Season 2/e1.mkv", 5_000_000_000)
        disk.file("/Volumes/Fake/Pile/Other/thing.zip", 3_000_000_000)
        disk.finish()
        let found = Accounting.otherCopies(of: [disk.node("/Volumes/Fake/TV/Show")], in: disk.tree)
        XCTAssertEqual(found.folders, [disk.node("/Volumes/Fake/Pile/Show.S01")])
    }

    func testTheBiggestOtherCopyComesFirst() {
        let disk = FakeDisk()
        disk.linked("/Volumes/Fake/TV/Show/e1.mkv", "/Volumes/Fake/Pile/Small/e1.mkv", 1_000_000_000)
        disk.linked("/Volumes/Fake/TV/Show/e2.mkv", "/Volumes/Fake/Pile/Big/e2.mkv", 9_000_000_000)
        disk.linked("/Volumes/Fake/TV/Show/e3.mkv", "/Volumes/Fake/Pile/Middle/e3.mkv", 5_000_000_000)
        disk.file("/Volumes/Fake/Pile/Other/thing.zip", 30_000_000_000)
        disk.finish()
        let found = Accounting.otherCopies(of: [disk.node("/Volumes/Fake/TV/Show")], in: disk.tree)
        XCTAssertEqual(found.folders, ["Big", "Middle", "Small"].map { disk.node("/Volumes/Fake/Pile/" + $0) })
    }

    func testAPlannedFileWithAnotherPathFreesNothing() {
        let disk = FakeDisk()
        disk.linked("/Volumes/Fake/Movies/Film.mkv", "/Volumes/Fake/Pile/Film.mkv", 5_000_000_000)
        disk.finish()
        let effect = Accounting.effect(of: [disk.node("/Volumes/Fake/Movies/Film.mkv")], except: [], in: disk.tree)
        XCTAssertEqual(effect.total, 0)
    }

    func testBothFilesTogetherFreeIt() {
        let disk = FakeDisk()
        disk.linked("/Volumes/Fake/Movies/Film.mkv", "/Volumes/Fake/Pile/Film.mkv", 5_000_000_000)
        disk.finish()
        let effect = Accounting.effect(
            of: [disk.node("/Volumes/Fake/Movies/Film.mkv"), disk.node("/Volumes/Fake/Pile/Film.mkv")], except: [], in: disk.tree)
        XCTAssertEqual(effect.total, 5_000_000_000)
    }

    func testWhatsBeenRemovedIsMarkedAllTheWayDown() {
        let disk = FakeDisk()
        let inner = disk.file("/Volumes/Fake/A/b/c.bin", 2_000_000_000)
        disk.finish()
        let top = disk.node("/Volumes/Fake/A")
        disk.tree.remove(top)
        XCTAssertTrue(disk.tree.nodes[Int(inner)].has(NodeFlag.gone))
        disk.tree.restore(top)
        XCTAssertFalse(disk.tree.nodes[Int(inner)].has(NodeFlag.gone))
    }

    func testTheAfterPictureAddsUpToTheDisk() {
        let disk = FakeDisk(capacity: 100_000_000_000, free: 10_000_000_000)
        disk.file("/Volumes/Fake/A/one.bin", 30_000_000_000)
        disk.file("/Volumes/Fake/A/two.bin", 20_000_000_000)
        disk.file("/Volumes/Fake/B/three.bin", 40_000_000_000)
        disk.finish()
        let ids = [disk.node("/Volumes/Fake/A")]
        let excluded = [disk.node("/Volumes/Fake/A/two.bin")]
        let effect = Accounting.effect(of: ids, except: excluded, in: disk.tree)
        let after = AfterPlan(tree: disk.tree, ids: ids, excluded: excluded, effect: effect)
        XCTAssertEqual(after.size(disk.tree.free), 40_000_000_000)
        XCTAssertEqual(after.size(disk.node("/Volumes/Fake/A")), 20_000_000_000)
        XCTAssertEqual(after.size(disk.node("/Volumes/Fake/A/one.bin")), 0)
        XCTAssertEqual(after.size(disk.node("/Volumes/Fake/A/two.bin")), 20_000_000_000)
        XCTAssertEqual(after.size(disk.node("/Volumes/Fake/B")), 40_000_000_000)
    }

    func testPutBackRestoresTheNumbers() {
        let disk = FakeDisk()
        let file = disk.file("/Volumes/Fake/A/one.bin", 30_000_000_000)
        disk.file("/Volumes/Fake/A/two.bin", 20_000_000_000)
        disk.finish()
        let before = disk.tree.totals[0]
        let folder = disk.node("/Volumes/Fake/A")
        disk.tree.remove(file)
        XCTAssertEqual(disk.tree.totals[Int(folder)], 20_000_000_000)
        disk.tree.restore(file)
        XCTAssertEqual(disk.tree.totals[Int(folder)], 50_000_000_000)
        XCTAssertEqual(disk.tree.totals[0], before)
        XCTAssertTrue(disk.tree.children(folder).contains(file))
    }
}

final class MediaAdviceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_793_000_000)

    private func library() -> FakeDisk {
        let disk = FakeDisk()
        for e in 1...6 {
            disk.linked(
                "/Volumes/Fake/Media/TV/Big Show/Season 01/Big Show - S01E0\(e).mkv",
                "/Volumes/Fake/Downloads/Torrents/Big.Show.S01/Big.Show.S01E0\(e).mkv", 9_000_000_000)
        }
        for s in ["Small One", "Small Two", "Small Three"] {
            for e in 1...4 { disk.file("/Volumes/Fake/Media/TV/\(s)/Season 01/\(s) - S01E0\(e).mkv", 1_800_000_000, kind: .video) }
        }
        disk.finish()
        return disk
    }

    func testABigSeriesIsNamedAndCompared() throws {
        let disk = library()
        let rows = Advisors.media(tree: disk.tree, facts: .none, now: now)
        let big = try XCTUnwrap(rows.first { $0.title == "Big Show" })
        XCTAssertTrue(big.subtitle.contains("6 episodes"), big.subtitle)
        XCTAssertTrue(big.subtitle.contains("5x your other series"), big.subtitle)
        XCTAssertEqual(big.tier, .yourCall)
        XCTAssertEqual(big.nodes, [disk.node("/Volumes/Fake/Media/TV/Big Show")])
    }

    func testASmallSeriesIsntCalledBig() throws {
        let disk = library()
        let small = try XCTUnwrap(Advisors.media(tree: disk.tree, facts: .none, now: now).first { $0.title == "Small One" })
        XCTAssertFalse(small.subtitle.contains("your other series"), small.subtitle)
    }

    func testHardLinksAreTheOtherCopy() throws {
        let disk = library()
        let big = try XCTUnwrap(Advisors.media(tree: disk.tree, facts: .none, now: now).first { $0.title == "Big Show" })
        XCTAssertEqual(big.bytes, 0)
        XCTAssertEqual(big.paperBytes, 54_000_000_000)
        XCTAssertEqual(big.gain, 54_000_000_000)
        XCTAssertEqual(big.otherCopies, [disk.node("/Volumes/Fake/Downloads/Torrents/Big.Show.S01")])
    }

    func testTwoShowsWithOneNameAreTwoRows() throws {
        let disk = FakeDisk()
        for e in 1...3 { disk.file("/Volumes/Fake/Media/TV/Doctor Who (1963)/Season 01/Doctor Who - S01E0\(e).mkv", 500_000_000, kind: .video) }
        for e in 1...3 { disk.file("/Volumes/Fake/Media/TV/Doctor Who (2005)/Season 01/Doctor Who - S01E0\(e).mkv", 2_000_000_000, kind: .video) }
        disk.finish()
        let rows = Advisors.media(tree: disk.tree, facts: .none, now: now)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(Set(rows.map(\.title)), ["Doctor Who (1963)", "Doctor Who (2005)"])
    }

    func testLooseEpisodesDontTakeTheFolderTheyreIn() throws {
        let disk = FakeDisk()
        for e in 1...9 { disk.file("/Volumes/Fake/TV/Show A - S01E0\(e).mkv", 10_000_000_000, kind: .video) }
        disk.file("/Volumes/Fake/TV/Show B - S01E01.mkv", 5_000_000_000, kind: .video)
        disk.finish()
        let row = try XCTUnwrap(Advisors.media(tree: disk.tree, facts: .none, now: now).first { $0.title == "Show A" })
        XCTAssertFalse(row.nodes.contains(disk.node("/Volumes/Fake/TV")))
        XCTAssertEqual(row.nodes.count, 9)
    }

    func testAFolderWithAnotherNameIsntTheShow() throws {
        let disk = FakeDisk()
        for e in 1...9 { disk.file("/Volumes/Fake/Stuff/Show A - S01E0\(e).mkv", 10_000_000_000, kind: .video) }
        disk.finish()
        let row = try XCTUnwrap(Advisors.media(tree: disk.tree, facts: .none, now: now).first)
        XCTAssertFalse(row.nodes.contains(disk.node("/Volumes/Fake/Stuff")))
    }

    func testAFilmsFolderIsOnlyTakenIfItsThatFilm() throws {
        let disk = FakeDisk()
        disk.file("/Volumes/Fake/Movies/Some Film (2020)/Some Film (2020).mkv", 9_000_000_000, kind: .video)
        disk.file("/Volumes/Fake/Movies/Loose Film.mkv", 9_000_000_000, kind: .video)
        disk.finish()
        let rows = Advisors.media(tree: disk.tree, facts: .none, now: now)
        XCTAssertEqual(rows.first { $0.title == "Some Film (2020)" }?.nodes, [disk.node("/Volumes/Fake/Movies/Some Film (2020)")])
        XCTAssertEqual(rows.first { $0.title == "Loose Film" }?.nodes, [disk.node("/Volumes/Fake/Movies/Loose Film.mkv")])
    }

    func testPlexAndSpotlightBecomeEvidence() throws {
        let disk = library()
        var facts = Facts()
        let path = "/Volumes/Fake/Media/TV/Small One/Season 01/Small One - S01E01.mkv"
        facts.plexFiles[path] = Facts.PlexFile(views: 1, lastViewed: nil)
        facts.plexFiles["/Volumes/Fake/Media/TV/Small One/Season 01/Small One - S01E02.mkv"] = Facts.PlexFile(views: 0, lastViewed: nil)
        facts.lastOpened[path] = now.addingTimeInterval(-86_400 * 3)
        let small = try XCTUnwrap(Advisors.media(tree: disk.tree, facts: facts, now: now).first { $0.title == "Small One" })
        XCTAssertTrue(small.subtitle.contains("1 of 2 watched in Plex"), small.subtitle)
        XCTAssertTrue(small.subtitle.contains("Opened"), small.subtitle)
    }

    func testAFreshTorrentIsCalledOut() throws {
        let disk = library()
        var facts = Facts()
        facts.torrents = [
            Facts.Torrent(path: "/Volumes/Fake/Downloads/Torrents/Big.Show.S01", name: "Big.Show.S01", finished: now.addingTimeInterval(-86_400 * 2))
        ]
        let big = try XCTUnwrap(Advisors.media(tree: disk.tree, facts: facts, now: now).first { $0.title == "Big Show" })
        XCTAssertEqual(big.otherCopiesTitle, "Include the torrent copy")
        XCTAssertTrue(big.otherCopiesNote?.contains("may still be seeding") == true, big.otherCopiesNote ?? "")
        XCTAssertTrue(big.otherCopiesCaution?.contains("may still be seeding") == true, "It's said again at the last look")
    }

    func testAnOldTorrentJustSaysWhatHappens() throws {
        let disk = library()
        var facts = Facts()
        facts.torrents = [
            Facts.Torrent(path: "/Volumes/Fake/Downloads/Torrents/Big.Show.S01", name: "Big.Show.S01", finished: now.addingTimeInterval(-86_400 * 30))
        ]
        let big = try XCTUnwrap(Advisors.media(tree: disk.tree, facts: facts, now: now).first { $0.title == "Big Show" })
        XCTAssertTrue(big.otherCopiesNote?.contains("stops seeding") == true, big.otherCopiesNote ?? "")
        XCTAssertNil(big.otherCopiesCaution)
    }

    func testAlreadyOnAnotherDisk() throws {
        let disk = library()
        var facts = Facts()
        for e in 1...4 {
            facts.elsewhere["small two - s01e0\(e).mkv"] = [DiskIndex.Entry(disk: "Spare", size: 1_810_000_000)]
        }
        let small = try XCTUnwrap(Advisors.media(tree: disk.tree, facts: facts, now: now).first { $0.title == "Small Two" })
        XCTAssertTrue(small.subtitle.hasPrefix("All 4 have the same name and size on Spare"), small.subtitle)
    }

    func testTwoQualitiesOfOneFilmAreOneDecision() throws {
        let disk = FakeDisk()
        disk.file("/Volumes/Fake/Media/Movies/Some Film 2020/Some Film 2020 - 2160p.mkv", 20_000_000_000, kind: .video)
        disk.file("/Volumes/Fake/Media/Movies/Some Film 2020/Some Film 2020.mkv", 8_000_000_000, kind: .video)
        disk.file("/Volumes/Fake/Media/Movies/Other Film/Other Film.mkv", 9_000_000_000, kind: .video)
        disk.finish()
        let rows = Advisors.media(tree: disk.tree, facts: .none, now: now)
        let group = try XCTUnwrap(rows.first { $0.title.hasPrefix("Some Film 2020") })
        XCTAssertEqual(group.parts.count, 2)
        XCTAssertEqual(group.title, "Some Film 2020: 2 versions")
        XCTAssertEqual(group.nodes.count, 2)
        // A film on its own isn't a choice between anything.
        XCTAssertEqual(rows.first { $0.title == "Other Film" }?.parts.count, 0)
    }

    func testSameNameDifferentSizeIsntTheSameFile() throws {
        let disk = library()
        var facts = Facts()
        for e in 1...4 {
            facts.elsewhere["small two - s01e0\(e).mkv"] = [DiskIndex.Entry(disk: "Spare", size: 900_000_000)]
        }
        let small = try XCTUnwrap(Advisors.media(tree: disk.tree, facts: facts, now: now).first { $0.title == "Small Two" })
        XCTAssertFalse(small.subtitle.contains("Spare"), small.subtitle)
    }
}

final class AppAdviceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_793_000_000)
    private let day: TimeInterval = 86_400

    private func fact(newest: Date?, running: Bool = false, signs: Int = 3, maker: String? = nil) -> AppFact {
        AppFact(
            path: "/Volumes/Fake/Applications/Thing.app", name: "Thing", bundleID: "com.maker.thing", fromAppStore: false, newestSign: newest,
            signCount: signs, isRunning: running, makerNote: maker,
            settings: ["/Volumes/Fake/Library/Caches/com.maker.thing", "/Volumes/Fake/Library/Preferences/com.maker.thing.plist"],
            data: ["/Volumes/Fake/Library/Application Support/Thing"])
    }

    private func disk() -> FakeDisk {
        let disk = FakeDisk()
        disk.file("/Volumes/Fake/Applications/Thing.app/Contents/MacOS/Thing", 500_000_000, kind: .app)
        disk.file("/Volumes/Fake/Library/Caches/com.maker.thing/blob", 100_000_000, kind: .cache)
        disk.file("/Volumes/Fake/Library/Application Support/Thing/work.db", 2_000_000_000)
        disk.finish()
        return disk
    }

    func testAQuietAppIsSuggestedWithItsCaches() throws {
        let d = disk()
        let row = try XCTUnwrap(Advisors.appRow(fact(newest: now.addingTimeInterval(-300 * day)), tree: d.tree, now: now))
        XCTAssertEqual(row.action, .uninstall)
        XCTAssertEqual(row.bytes, 600_000_000)
        XCTAssertTrue(row.subtitle.contains("No sign of use for"), row.subtitle)
        // Too small to be on the map, but it still goes.
        XCTAssertEqual(row.extraPaths, ["/Volumes/Fake/Library/Preferences/com.maker.thing.plist"])
    }

    func testItsDataIsYourChoice() throws {
        let d = disk()
        let row = try XCTUnwrap(Advisors.appRow(fact(newest: now.addingTimeInterval(-300 * day)), tree: d.tree, now: now))
        XCTAssertEqual(row.alsoNodes, [d.node("/Volumes/Fake/Library/Application Support/Thing")])
        XCTAssertFalse(row.nodes.contains(d.node("/Volumes/Fake/Library/Application Support/Thing")))
    }

    func testAnyRecentSignKeepsItQuiet() {
        let d = disk()
        XCTAssertNil(Advisors.appRow(fact(newest: now.addingTimeInterval(-20 * day)), tree: d.tree, now: now))
    }

    func testNoSignsMeansWeDontKnow() {
        let d = disk()
        XCTAssertNil(Advisors.appRow(fact(newest: nil, signs: 0), tree: d.tree, now: now))
    }

    func testARunningAppIsNeverSuggested() {
        let d = disk()
        XCTAssertNil(Advisors.appRow(fact(newest: now.addingTimeInterval(-300 * day), running: true), tree: d.tree, now: now))
    }

    func testItSaysWhenItsMakerIsStillAround() throws {
        let d = disk()
        let row = try XCTUnwrap(
            Advisors.appRow(
                fact(newest: now.addingTimeInterval(-300 * day), maker: "Helper, by the same developer, is running."), tree: d.tree, now: now))
        XCTAssertTrue(row.subtitle.contains("by the same developer"), row.subtitle)
    }

    func testWordingStatesFactsNotVerdicts() throws {
        let d = disk()
        let row = try XCTUnwrap(Advisors.appRow(fact(newest: now.addingTimeInterval(-300 * day)), tree: d.tree, now: now))
        for word in ["unused", "junk", "useless"] {
            XCTAssertFalse((row.title + row.subtitle + row.detail).lowercased().contains(word), word)
        }
    }
}

final class ProjectAdviceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_793_000_000)

    private func disk() -> FakeDisk {
        let disk = FakeDisk()
        disk.file("/Volumes/Fake/dev/old/data.bin", 2_000_000_000)
        disk.finish()
        return disk
    }

    private func fact(clean: Bool = true, pushed: Bool = true, remote: String? = "git@github.com:someone/old.git", age: TimeInterval = 300) -> Facts {
        var facts = Facts()
        facts.repos["/Volumes/Fake/dev/old"] = Facts.RepoFact(
            path: "/Volumes/Fake/dev/old", lastCommit: now.addingTimeInterval(-age * 86_400), remote: remote, isClean: clean, allPushed: pushed)
        return facts
    }

    func testAQuietPushedProjectCanGo() throws {
        let row = try XCTUnwrap(Advisors.projects(tree: disk().tree, facts: fact(), now: now).first)
        XCTAssertEqual(row.tier, .yourCall)
        XCTAssertTrue(row.subtitle.contains("github.com/someone/old"), row.subtitle)
    }

    func testNeverTheOnlyCopyOfYourWork() {
        let d = disk()
        XCTAssertTrue(Advisors.projects(tree: d.tree, facts: fact(clean: false), now: now).isEmpty)
        XCTAssertTrue(Advisors.projects(tree: d.tree, facts: fact(pushed: false), now: now).isEmpty)
        XCTAssertTrue(Advisors.projects(tree: d.tree, facts: fact(remote: nil), now: now).isEmpty)
    }

    func testARecentCommitKeepsItQuiet() {
        XCTAssertTrue(Advisors.projects(tree: disk().tree, facts: fact(age: 20), now: now).isEmpty)
    }
}

final class GitTests: XCTestCase {
    private var root = ""
    /// Long after the commits these make, because a project with a recent commit isn't looked at any further.
    private let later = Date().addingTimeInterval(TimeInterval(Advisors.projectQuietDays + 1) * 86_400)

    override func setUpWithError() throws {
        try XCTSkipUnless(Git.isAvailable)
        root = NSTemporaryDirectory() + "HeadroomGit-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: root)
    }

    private func git(_ arguments: String..., in path: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Git.tool!)
        process.arguments = ["-C", path, "-c", "user.name=test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false"] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }

    /// A project with a remote, everything pushed.
    private func project() throws -> String {
        let fm = FileManager.default
        let remote = root + "/remote.git", work = root + "/work"
        try fm.createDirectory(atPath: remote, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: work, withIntermediateDirectories: true)
        git("init", "--bare", in: remote)
        git("init", "-b", "main", in: work)
        try "hello".write(toFile: work + "/a.txt", atomically: false, encoding: .utf8)
        git("add", ".", in: work)
        git("commit", "-m", "first", in: work)
        git("remote", "add", "origin", remote, in: work)
        git("push", "-u", "origin", "main", in: work)
        return work
    }

    func testEverythingPushed() throws {
        let fact = try XCTUnwrap(Git.read(try project(), now: later))
        XCTAssertTrue(fact.isClean)
        XCTAssertTrue(fact.allPushed)
        XCTAssertNotNil(fact.remote)
        XCTAssertNotNil(fact.lastCommit)
    }

    func testUncommittedWork() throws {
        let work = try project()
        try "more".write(toFile: work + "/b.txt", atomically: false, encoding: .utf8)
        XCTAssertEqual(Git.read(work, now: later)?.isClean, false)
    }

    func testAnUnpushedCommit() throws {
        let work = try project()
        try "more".write(toFile: work + "/a.txt", atomically: false, encoding: .utf8)
        git("commit", "-am", "second", in: work)
        XCTAssertEqual(Git.read(work, now: later)?.allPushed, false)
    }

    func testABranchThatsNowhereElse() throws {
        let work = try project()
        git("branch", "side", in: work)
        XCTAssertEqual(Git.read(work, now: later)?.allPushed, false)
    }

    func testABranchWhoseRemoteBranchIsGone() throws {
        let work = try project()
        git("checkout", "-b", "side", in: work)
        git("push", "-u", "origin", "side", in: work)
        git("checkout", "main", in: work)
        git("push", "origin", "--delete", "side", in: work)
        git("fetch", "--prune", in: work)
        XCTAssertEqual(Git.read(work, now: later)?.allPushed, false)
    }

    func testAStash() throws {
        let work = try project()
        try "more".write(toFile: work + "/a.txt", atomically: false, encoding: .utf8)
        git("stash", in: work)
        XCTAssertEqual(Git.read(work, now: later)?.allPushed, false)
    }

    func testADetachedHead() throws {
        let work = try project()
        git("checkout", "--detach", in: work)
        XCTAssertEqual(Git.read(work, now: later)?.allPushed, false)
    }

    func testAnotherWorkingFolder() throws {
        let work = try project()
        git("worktree", "add", root + "/other", "-b", "elsewhere", in: work)
        git("push", "-u", "origin", "elsewhere", in: root + "/other")
        XCTAssertEqual(Git.read(work, now: later)?.allPushed, false)
    }
}

final class WinsTests: XCTestCase {
    func testBuildOutputInAQuietProjectIsAQuickWin() {
        let rules = RuleBook(homePath: "/Users/nobody")
        let disk = FakeDisk()
        disk.file("/Volumes/Fake/quiet/node_modules/x/big.bin", 200_000_000)
        disk.file("/Volumes/Fake/busy/node_modules/x/big.bin", 200_000_000)
        disk.finish()
        // Mark them the way the scanner would.
        let tree = disk.tree
        let id = rules.ruleID(forName: "node_modules")
        for path in ["/Volumes/Fake/quiet/node_modules", "/Volumes/Fake/busy/node_modules"] {
            let node = disk.node(path)
            tree.nodes[Int(node)].rule = id
            tree.nodes[Int(node)].flags |= NodeFlag.ruleRoot
        }
        tree.changeableStatRow(disk.node("/Volumes/Fake/busy"))[DiskTree.statRecent14] = 10
        let rows = Wins.build(tree: tree, rules: rules, recipeFound: { _, _ in true })
        let quiet = rows.first { $0.isQuick && $0.title == "node_modules" }
        let busy = rows.first { !$0.isQuick && $0.title == "node_modules" }
        XCTAssertEqual(quiet?.nodes, [disk.node("/Volumes/Fake/quiet/node_modules")])
        XCTAssertEqual(busy?.nodes, [disk.node("/Volumes/Fake/busy/node_modules")])
        XCTAssertNotNil(busy?.inUse)
    }

    /// A folder the way the scanner would mark it, under a rule found by its title.
    private func mark(_ disk: FakeDisk, _ path: String, _ bytes: UInt64, rule: UInt16) {
        disk.file(path + "/data.bin", bytes)
        let node = disk.node(path)
        disk.tree.nodes[Int(node)].rule = rule
        disk.tree.nodes[Int(node)].flags |= NodeFlag.ruleRoot
    }

    func testWithNothingToRebuildItFromItsNotAQuickWin() throws {
        let rules = RuleBook(homePath: "/Users/nobody")
        let disk = FakeDisk()
        let id = rules.ruleID(forName: "node_modules")
        mark(disk, "/Volumes/Fake/fine/node_modules", 200_000_000, rule: id)
        mark(disk, "/Volumes/Fake/lost/node_modules", 200_000_000, rule: id)
        disk.finish()
        let rows = Wins.build(
            tree: disk.tree, rules: rules,
            recipeFound: { folder, recipe in
                XCTAssertEqual(recipe, ["package.json"])
                return folder.hasSuffix("/fine")
            })
        let fine = try XCTUnwrap(rows.first { $0.id == "group:node_modules" })
        let lost = try XCTUnwrap(rows.first { $0.id == "group:node_modules:no-recipe" })
        XCTAssertTrue(fine.isQuick)
        XCTAssertEqual(fine.tier, .rebuilds)
        XCTAssertFalse(lost.isQuick)
        XCTAssertEqual(lost.tier, .yourCall)
        XCTAssertEqual(lost.nodes, [disk.node("/Volumes/Fake/lost/node_modules")])
        XCTAssertTrue(lost.subtitle.contains("No manifest"))
    }

    func testARecipeCanBeAnyOfSeveralNames() throws {
        let folder = NSTemporaryDirectory() + "headroom-recipe-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let python = ["requirements*", "pyproject.toml"]
        XCTAssertFalse(Wins.recipeIsThere(in: folder, python))
        FileManager.default.createFile(atPath: folder + "/requirements.lock.txt", contents: Data())
        XCTAssertTrue(Wins.recipeIsThere(in: folder, python))
        XCTAssertFalse(Wins.recipeIsThere(in: folder, ["package.json"]))
        XCTAssertFalse(Wins.recipeIsThere(in: folder + "/nowhere", python))
    }

    /// The same question about the disk isn't asked of it again for a couple of minutes.
    func testAnAnswerAboutTheDiskIsRememberedForAWhile() {
        let question = "test-" + UUID().uuidString
        let start = Date()
        var looks = 0
        func ask(at now: Date, _ answer: Bool) -> Bool {
            JustLooked.answer(question, now: now) {
                looks += 1; return answer
            }
        }
        XCTAssertFalse(ask(at: start, false))
        XCTAssertFalse(ask(at: start.addingTimeInterval(60), true), "still the answer from a minute ago")
        XCTAssertEqual(looks, 1)
        XCTAssertTrue(ask(at: start.addingTimeInterval(JustLooked.goodFor + 1), true), "old enough to look again")
        XCTAssertEqual(looks, 2)
    }

    func testAnOpenAppsCacheIsntAQuickWin() throws {
        let running: Set<String> = ["com.example.open", Wins.runningKey(name: "Plex Media Server")]
        XCTAssertTrue(Wins.isOpen(folder: "com.example.open", running: running))
        XCTAssertTrue(Wins.isOpen(folder: "com.example.open.ShipIt", running: running), "A helper's cache belongs to its app")
        XCTAssertTrue(Wins.isOpen(folder: "PlexMediaServer", running: running), "Named for the app itself")
        XCTAssertFalse(Wins.isOpen(folder: "com.example.openish", running: running))
        XCTAssertFalse(Wins.isOpen(folder: "com.example.closed", running: running))
    }

    func testTheSmallCachesOnlyHoldClosedAppsItCanName() throws {
        let rules = RuleBook(homePath: "/Users/nobody")
        let id = try XCTUnwrap(rules.ruleID(titled: "App cache"))
        let disk = FakeDisk()
        mark(disk, "/Volumes/Fake/Caches/com.example.closed", 60_000_000, rule: id)
        mark(disk, "/Volumes/Fake/Caches/com.example.open", 60_000_000, rule: id)
        mark(disk, "/Volumes/Fake/Caches/com.example.open.ShipIt", 60_000_000, rule: id)
        mark(disk, "/Volumes/Fake/Caches/mystery", 60_000_000, rule: id)
        mark(disk, "/Volumes/Fake/Caches/CloudKit", 60_000_000, rule: id)
        mark(disk, "/Volumes/Fake/Caches/com.apple.something", 60_000_000, rule: id)
        disk.finish()
        let rows = Wins.build(tree: disk.tree, rules: rules, running: ["com.example.open"])
        let small = try XCTUnwrap(rows.first { $0.id == Wins.smallerCachesID })
        XCTAssertEqual(small.nodes, [disk.node("/Volumes/Fake/Caches/com.example.closed")])
    }

    func testABigCacheOfAnOpenAppIsInUseAndMacOSsOwnIsLeftOut() throws {
        let rules = RuleBook(homePath: "/Users/nobody")
        let id = try XCTUnwrap(rules.ruleID(titled: "App cache"))
        let disk = FakeDisk()
        mark(disk, "/Volumes/Fake/Caches/Codex", 300_000_000, rule: id)
        mark(disk, "/Volumes/Fake/Caches/Quiet", 300_000_000, rule: id)
        mark(disk, "/Volumes/Fake/Caches/GeoServices", 300_000_000, rule: id)
        disk.finish()
        let rows = Wins.build(tree: disk.tree, rules: rules, running: [Wins.runningKey(name: "Codex")])
        let open = try XCTUnwrap(rows.first { $0.nodes == [disk.node("/Volumes/Fake/Caches/Codex")] })
        XCTAssertFalse(open.isQuick)
        XCTAssertNotNil(open.inUse)
        XCTAssertEqual(rows.first { $0.nodes == [disk.node("/Volumes/Fake/Caches/Quiet")] }?.isQuick, true)
        XCTAssertNil(rows.first { $0.nodes == [disk.node("/Volumes/Fake/Caches/GeoServices")] })
    }

    func testAModelCacheIsNeverOneSuggestion() throws {
        // It also holds the login, so only the models in it are ever suggested.
        let rules = RuleBook(homePath: "/Users/nobody")
        let id = try XCTUnwrap(rules.ruleID(titled: "Hugging Face models"))
        let disk = FakeDisk()
        mark(disk, "/Volumes/Fake/LLM/huggingface", 2_000_000_000, rule: id)
        disk.finish()
        XCTAssertTrue(Wins.build(tree: disk.tree, rules: rules).filter { $0.nodes.contains(disk.node("/Volumes/Fake/LLM/huggingface")) }.isEmpty)
    }

    func testAToolsCacheItDoesntKnowIsntTakenForGranted() throws {
        let rules = RuleBook(homePath: "/Users/nobody")
        let id = try XCTUnwrap(rules.ruleID(titled: "Tool cache"))
        let disk = FakeDisk()
        mark(disk, "/Volumes/Fake/.cache/pip", 300_000_000, rule: id)
        mark(disk, "/Volumes/Fake/.cache/some-voice-model", 300_000_000, rule: id)
        disk.finish()
        let rows = Wins.build(tree: disk.tree, rules: rules)
        let known = try XCTUnwrap(rows.first { $0.nodes == [disk.node("/Volumes/Fake/.cache/pip")] })
        XCTAssertTrue(known.isQuick)
        XCTAssertEqual(known.tier, .rebuilds)
        let unknown = try XCTUnwrap(rows.first { $0.nodes == [disk.node("/Volumes/Fake/.cache/some-voice-model")] })
        XCTAssertFalse(unknown.isQuick)
        XCTAssertTrue(unknown.askFirst, "The slider never picks it")
        XCTAssertEqual(unknown.tier, .redownload)
    }
}

final class LayoutTests: XCTestCase {
    func testPlannedPiecesAreMarked() {
        let disk = FakeDisk()
        disk.file("/Volumes/Fake/A/big.bin", 100_000_000_000)
        disk.file("/Volumes/Fake/B/other.bin", 100_000_000_000)
        disk.finish()
        let target = disk.node("/Volumes/Fake/A")
        let layout = RingLayout.build(tree: disk.tree, focus: 0, colorer: { _ in .zero }, marked: { $0 == target })
        XCTAssertEqual(layout.pieces.first { $0.node == target }?.marked, 1)
        XCTAssertEqual(layout.pieces.first { $0.node == disk.node("/Volumes/Fake/B") }?.marked, 0)
    }

    func testTheAfterPictureIsARealRing() {
        let disk = FakeDisk(capacity: 300_000_000_000, free: 100_000_000_000)
        disk.file("/Volumes/Fake/A/big.bin", 100_000_000_000)
        disk.file("/Volumes/Fake/B/other.bin", 100_000_000_000)
        disk.finish()
        let ids = [disk.node("/Volumes/Fake/A")]
        let effect = Accounting.effect(of: ids, except: [], in: disk.tree)
        let after = AfterPlan(tree: disk.tree, ids: ids, excluded: [], effect: effect)
        let layout = RingLayout.build(tree: disk.tree, focus: 0, colorer: { _ in .zero }, after: after)
        XCTAssertNil(layout.pieces.first { $0.node == ids[0] })
        let free = layout.pieces.first { $0.node == disk.tree.free }
        XCTAssertEqual(free?.size, 200_000_000_000)
    }

    func testFreeAndHiddenCoverTheirShareOfTheRing() {
        // Nothing inside Free or Hidden is drawn, so how far out they reach decides how big they look.
        let disk = FakeDisk(capacity: 400_000_000_000, free: 100_000_000_000)
        disk.file("/Volumes/Fake/A/B/C/deep.bin", 150_000_000_000)
        disk.file("/Volumes/Fake/D/shallow.bin", 110_000_000_000)
        disk.tree.nodes[Int(disk.tree.hidden)].bytes = 40_000_000_000
        disk.finish()
        let layout = RingLayout.build(tree: disk.tree, focus: 0, colorer: { _ in .zero })
        func area(_ p: Piece) -> Double { Double(p.sweep) * Double(p.r1 * p.r1 - p.r0 * p.r0) }
        let drawn = layout.pieces.map(area).reduce(0, +)
        for (id, share) in [(disk.tree.free, 0.25), (disk.tree.hidden, 0.10)] {
            let piece = layout.pieces.first { $0.node == id }
            XCTAssertEqual(piece.map(area) ?? 0, share * drawn, accuracy: 0.002 * drawn)
        }
    }
}

final class SafetyTests: XCTestCase {
    func testWhatsNeverOffered() {
        let home = NSHomeDirectory()
        for path in [
            "/", home, "/Applications", "/System/Library/CoreServices", home + "/Library", home + "/.ssh/id_rsa",
            home + "/Library/Keychains/login.keychain-db", home + "/Library/Mail/x", "/usr/local/bin/x", home + "/.Trash", home + "/Downloads",
            home + "/Documents",
            home + "/Library/Mail", home + "/Library/Messages", home + "/.gnupg", home + "/Library/Mobile Documents", home + "/Library/CloudStorage",
            home + "/Music/Music",
            home + "/Pictures/Photos Library.photoslibrary", home + "/Pictures/Photos Library.photoslibrary/originals/a.jpg",
            "/Applications/Thing.app/Contents/Resources/x", "/Volumes/Spare/Thing.app/Contents",
            // Whatever comes before the ending, dots and letters of any alphabet.
            home + "/Music/Song.band/Media/take.aif", home + "/Movies/Film.fcpbundle/Original Media/a.mov",
            home + "/Developer-old/My.Great.framework/Versions/A/x", home + "/Movies/Ferie på hytta.imovielibrary",
            home + "/Movies/Ferie på hytta.imovielibrary/Shared/x", home + "/Movies/映画.tvlibrary",
        ] {
            XCTAssertFalse(Safety.canTrash(path), path)
        }
    }

    func testWhatCanGo() {
        let home = NSHomeDirectory()
        for path in [
            home + "/Downloads/x.zip", home + "/Library/Caches/com.maker.app", "/Applications/Thing.app", "/Volumes/Spare/Media/x.mkv",
            "/System/Volumes/Data" + home + "/Movies/x.mov",
            // A package itself, and names that only have an ending inside them.
            home + "/Movies/Film.fcpbundle", home + "/Downloads/Thing.app.zip", home + "/Movies/band/take.aif",
            home + "/Movies/My.application/notes.txt", home + "/Movies/Ferie på hytta.imovielibrary.zip",
        ] {
            XCTAssertTrue(Safety.canTrash(path), path)
        }
    }

    func testAnAppsSettingsGoOnlyWithAnUninstall() {
        let plist = NSHomeDirectory() + "/Library/Preferences/com.maker.app.plist"
        XCTAssertFalse(Safety.canTrash(plist))
        XCTAssertTrue(Safety.canUninstall(plist))
        XCTAssertFalse(Safety.canUninstall(NSHomeDirectory() + "/Library/Preferences/ByHost"))
    }
}

final class CleanerTests: XCTestCase {
    private var root = ""
    private var previousLimit: String?

    override func setUpWithError() throws {
        root = NSTemporaryDirectory() + "HeadroomTests-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        previousLimit = Cleaner.onlyInside
        Cleaner.onlyInside = root
    }

    override func tearDownWithError() throws {
        // A lock, a rule against deleting or a folder nothing may be written in would keep the test's own files there for good.
        var made = [root]
        if let all = FileManager.default.enumerator(atPath: root) { while let name = all.nextObject() as? String { made.append(root + "/" + name) } }
        for path in made where isLocked(path) || rules(on: path) != nil || access(path, W_OK) != 0 {
            lchflags(path, 0)
            if let none = acl_init(0) {
                acl_set_link_np(path, ACL_TYPE_EXTENDED, none)
                acl_free(UnsafeMutableRawPointer(none))
            }
            lchmod(path, 0o755)
        }
        try? FileManager.default.removeItem(atPath: root)
        Cleaner.onlyInside = previousLimit
    }

    private func write(_ path: String, _ text: String = String(repeating: "x", count: 5000)) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: path, atomically: false, encoding: .utf8)
    }

    private func isLocked(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_flags & UInt32(UF_IMMUTABLE) != 0
    }

    /// The access rules (the ACL) on a file or folder, as text. Nil when it has none.
    private func rules(on path: String) -> String? {
        guard let acl = acl_get_link_np(path, ACL_TYPE_EXTENDED) else { return nil }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        guard let text = acl_to_text(acl, nil) else { return nil }
        defer { acl_free(text) }
        return String(cString: text)
    }

    /// The rule the folders of a home folder have: nobody may delete or rename it.
    private func forbidDeleting(_ path: String) throws {
        let chmod = Process()
        chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmod.arguments = ["+a", "everyone deny delete", path]
        try chmod.run()
        chmod.waitUntilExit()
        XCTAssertEqual(rules(on: path)?.contains("deny:delete"), true)
    }

    private func attribute(_ name: String, of path: String) -> String? {
        var bytes = [UInt8](repeating: 0, count: 64)
        let count = getxattr(path, name, &bytes, bytes.count, 0, XATTR_NOFOLLOW)
        return count < 0 ? nil : String(decoding: bytes.prefix(count), as: UTF8.self)
    }

    private func code(of error: Error) -> POSIXErrorCode? { (error as? POSIXError)?.code }

    func testNothingOutsideTheAllowedPlaceCanBeTouched() {
        XCTAssertFalse(Cleaner.mayTouch(NSHomeDirectory() + "/Documents/anything"))
        XCTAssertThrowsError(try Cleaner.trash(NSHomeDirectory() + "/Documents/anything"))
        XCTAssertThrowsError(try Cleaner.putBack(CleanedThing(itemID: "a", title: "a", original: "/Users/x", inTrash: "/Users/x/.Trash/a", bytes: 0)))
        XCTAssertThrowsError(
            try Cleaner.deleteForGood(
                CleanedThing(itemID: "a", title: "a", original: root + "/a", inTrash: NSHomeDirectory() + "/.Trash/a", bytes: 0)))
    }

    func testOnlyWhatsInTheTrashCanBeDeletedForGood() throws {
        try write(root + "/plain/file")
        XCTAssertThrowsError(
            try Cleaner.deleteForGood(CleanedThing(itemID: "a", title: "a", original: root + "/a", inTrash: root + "/plain/file", bytes: 0)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/plain/file"))
        try write(root + "/.Trash/gone")
        try Cleaner.deleteForGood(
            CleanedThing(
                itemID: "a", title: "a", original: root + "/a", inTrash: root + "/.Trash/gone", bytes: 0,
                identity: Cleaner.identity(of: root + "/.Trash/gone")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/.Trash/gone"))
    }

    func testPuttingBackNeverReplacesAnything() throws {
        try write(root + "/.Trash/thing", "old")
        try write(root + "/thing", "new")
        let thing = CleanedThing(
            itemID: "a", title: "a", original: root + "/thing", inTrash: root + "/.Trash/thing", bytes: 0,
            identity: Cleaner.identity(of: root + "/.Trash/thing"))
        XCTAssertThrowsError(try Cleaner.putBack(thing))
        XCTAssertEqual(try String(contentsOfFile: root + "/thing", encoding: .utf8), "new")
        try FileManager.default.removeItem(atPath: root + "/thing")
        try Cleaner.putBack(thing)
        XCTAssertEqual(try String(contentsOfFile: root + "/thing", encoding: .utf8), "old")
    }

    func testPuttingBackRemakesAMissingFolder() throws {
        try write(root + "/.Trash/thing")
        try Cleaner.putBack(
            CleanedThing(
                itemID: "a", title: "a", original: root + "/gone/deep/thing", inTrash: root + "/.Trash/thing", bytes: 0,
                identity: Cleaner.identity(of: root + "/.Trash/thing")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/gone/deep/thing"))
    }

    /// A record from before files were told apart says nothing about which file it was. Whatever has that name now stays.
    func testWithNothingToTellItByItsNeitherDeletedNorPutBack() throws {
        try write(root + "/.Trash/thing", "whose is this?")
        let thing = CleanedThing(itemID: "a", title: "a", original: root + "/thing", inTrash: root + "/.Trash/thing", bytes: 0)
        XCTAssertFalse(Cleaner.isStillThat(thing))
        XCTAssertThrowsError(try Cleaner.deleteForGood(thing), "counted as left in the Trash")
        XCTAssertThrowsError(try Cleaner.putBack(thing))
        XCTAssertEqual(try String(contentsOfFile: root + "/.Trash/thing", encoding: .utf8), "whose is this?")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/thing"))
    }

    /// When a move to the Trash doesn't say where the file went, it's found there by which file it is.
    func testWhatWentToTheTrashIsFoundByWhichFileItIs() throws {
        try write(root + "/thing.txt", "one")
        try write(root + "/.Trash/thing.txt", "an older one with the same name")
        let wanted = try XCTUnwrap(Cleaner.identity(of: root + "/thing.txt"))
        XCTAssertNil(Cleaner.findInTrash(wanted, from: root + "/thing.txt"))
        try FileManager.default.moveItem(atPath: root + "/thing.txt", toPath: root + "/.Trash/thing 2.txt")
        XCTAssertEqual(Cleaner.findInTrash(wanted, from: root + "/thing.txt"), root + "/.Trash/thing 2.txt")
    }

    /// A link at the destination that points back at the original has the same bytes, and isn't a copy of anything.
    func testALinkAtTheDestinationIsNeverTakenForTheCopy() throws {
        try write(root + "/from/ep.mkv", "the only copy")
        try FileManager.default.createDirectory(atPath: root + "/to", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: root + "/to/ep.mkv", withDestinationPath: root + "/from/ep.mkv")
        XCTAssertThrowsError(try Cleaner.copyAndVerify(root + "/from/ep.mkv", into: root + "/to", stop: LockedFlag()) { _ in }) { error in
            guard case Cleaner.Failure.wouldOverwrite = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: root + "/to/ep.mkv"), root + "/from/ep.mkv")
    }

    func testAFolderIsNeverCopiedThroughALink() throws {
        try write(root + "/from/Show/ep.mkv", "episode")
        try FileManager.default.createDirectory(atPath: root + "/elsewhere", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: root + "/to", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: root + "/to/Show", withDestinationPath: root + "/elsewhere")
        XCTAssertThrowsError(try Cleaner.copyAndVerify(root + "/from/Show", into: root + "/to", stop: LockedFlag()) { _ in })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root + "/elsewhere"), [])
    }

    func testTheSameLinkAlreadyThereIsFineAndAnotherIsNot() throws {
        try write(root + "/from/Show/ep.mkv", "episode")
        try FileManager.default.createSymbolicLink(atPath: root + "/from/Show/latest", withDestinationPath: "ep.mkv")
        try FileManager.default.createDirectory(atPath: root + "/to/Show", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: root + "/to/Show/latest", withDestinationPath: "ep.mkv")
        XCTAssertNoThrow(try Cleaner.copyAndVerify(root + "/from/Show", into: root + "/to", stop: LockedFlag()) { _ in })
        try FileManager.default.removeItem(atPath: root + "/to/Show/latest")
        try FileManager.default.createSymbolicLink(atPath: root + "/to/Show/latest", withDestinationPath: "something-else")
        XCTAssertThrowsError(try Cleaner.copyAndVerify(root + "/from/Show", into: root + "/to", stop: LockedFlag()) { _ in })
    }

    /// Left out of the copy, it would go to the Trash with the original and exist nowhere else.
    func testSomethingThatCantBeCopiedStopsTheMove() throws {
        try write(root + "/from/Project/notes.txt", "notes")
        XCTAssertEqual(mkfifo(root + "/from/Project/pipe", 0o644), 0)
        XCTAssertThrowsError(try Cleaner.copyAndVerify(root + "/from/Project", into: root + "/to", stop: LockedFlag()) { _ in }) { error in
            guard case Cleaner.Failure.cantCopy = error else { return XCTFail("\(error)") }
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/from/Project/notes.txt"))
    }

    func testAMoveOntoItselfIsRefused() throws {
        try write(root + "/here/file.bin")
        XCTAssertThrowsError(try Cleaner.copyAndVerify(root + "/here/file.bin", into: root + "/here", stop: LockedFlag()) { _ in })
        XCTAssertTrue(Cleaner.moveIsOntoItself(root + "/here/file.bin", into: root + "/here"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/here/file.bin"))
    }

    func testAMoveIntoItselfIsRefused() throws {
        try write(root + "/here/inner/file.bin")
        XCTAssertThrowsError(try Cleaner.copyAndVerify(root + "/here", into: root + "/here/inner/deep", stop: LockedFlag()) { _ in })
        XCTAssertTrue(Cleaner.moveIsOntoItself(root + "/here", into: root + "/here/inner/deep"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/here/inner/deep"))
    }

    func testAMoveThroughALinkBackToItselfIsRefused() throws {
        try write(root + "/here/file.bin")
        try FileManager.default.createSymbolicLink(atPath: root + "/link", withDestinationPath: root + "/here")
        XCTAssertThrowsError(try Cleaner.copyAndVerify(root + "/here/file.bin", into: root + "/link", stop: LockedFlag()) { _ in })
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/here/file.bin"))
    }

    func testAFileThatLaterTookItsNameIsLeftAlone() throws {
        try write(root + "/.Trash/thing", "the original")
        let identity = Cleaner.identity(of: root + "/.Trash/thing")
        try FileManager.default.removeItem(atPath: root + "/.Trash/thing")
        try write(root + "/.Trash/thing", "something else entirely")
        let thing = CleanedThing(
            itemID: "a", title: "a", original: root + "/back", inTrash: root + "/.Trash/thing", bytes: 0,
            identity: identity == Cleaner.identity(of: root + "/.Trash/thing") ? "0:0" : identity)
        XCTAssertEqual(try Cleaner.deleteForGood(thing), false)
        XCTAssertThrowsError(try Cleaner.putBack(thing))
        XCTAssertEqual(try String(contentsOfFile: root + "/.Trash/thing", encoding: .utf8), "something else entirely")
    }

    func testOnlyWhatWasInTheTrashThenGoes() throws {
        try write(root + "/.Trash/old")
        let then = Cleaner.trashContents(root + "/.Trash")
        try write(root + "/.Trash/new")
        XCTAssertEqual(Cleaner.deleteFromTrash(then), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/.Trash/old"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/.Trash/new"))
    }

    func testNothingOutsideATrashIsDeletedAsIfItWere() throws {
        try write(root + "/plain/file")
        XCTAssertEqual(Cleaner.deleteFromTrash([root + "/plain/file"]), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/plain/file"))
    }

    func testAPlannedThingOnAnUnpluggedDiskStaysPlanned() {
        let item = PlanItem(id: "a", title: "a", note: "", tierRaw: Tier.yourCall.rawValue, paths: ["/Volumes/NoSuchDiskHere/thing"])
        let result = PlanChecks.run(items: [item], trueBytes: [:], otherCopy: [:], runningApps: [])
        XCTAssertEqual(result["a"]?.isGone, false)
        XCTAssertEqual(result["a"]?.problems, [.diskMissing("NoSuchDiskHere")])
    }

    func testADifferentDiskWithTheSameNameIsntTouched() throws {
        try write(root + "/thing")
        let item = PlanItem(id: "a", title: "a", note: "", tierRaw: Tier.rebuilds.rawValue, paths: [root + "/thing"], diskID: "not-this-disk")
        let result = PlanChecks.run(items: [item], trueBytes: [:], otherCopy: [:], runningApps: [])
        XCTAssertEqual(result["a"]?.canGo, false)
    }

    func testEveryPathInAPlanMustBeOnTheRecordedDisk() throws {
        let thing = root + "/thing"
        try write(thing)
        guard let diskID = Cleaner.diskID(of: thing) else { return XCTFail("test fixture has no disk identity") }
        let item = PlanItem(
            id: "a", title: "a", note: "", tierRaw: Tier.rebuilds.rawValue, paths: [thing, "/dev/null"], diskID: diskID)
        let result = PlanChecks.run(items: [item], trueBytes: [:], otherCopy: [:], runningApps: [])
        XCTAssertEqual(result["a"]?.problems.first, .differentDisk(Cleaner.diskName(of: "/dev/null")))
        XCTAssertEqual(result["a"]?.canGo, false)
    }

    func testAMoveToWhereItAlreadyIsStops() throws {
        try write(root + "/here/thing")
        let item = PlanItem(
            id: "a", title: "a", note: "", tierRaw: Tier.yourCall.rawValue, paths: [root + "/here/thing"], step: .move(folder: root + "/here"))
        let result = PlanChecks.run(items: [item], trueBytes: [:], otherCopy: [:], runningApps: [])
        XCTAssertEqual(result["a"]?.problems.contains(.alreadyThere), true)
    }

    func testCopyingAFolderChecksEveryFile() throws {
        try write(root + "/from/Show/Season 1/ep1.mkv")
        try write(root + "/from/Show/Season 1/ep2.mkv", "other contents")
        try write(root + "/from/Show/info.nfo", "nfo")
        try Cleaner.copyAndVerify(root + "/from/Show", into: root + "/to/TV", stop: LockedFlag()) { _ in }
        let fm = FileManager.default
        XCTAssertTrue(fm.contentsEqual(atPath: root + "/from/Show", andPath: root + "/to/TV/Show"))
        // The original is untouched: it only goes once the caller moves it to the Trash.
        XCTAssertTrue(fm.fileExists(atPath: root + "/from/Show/info.nfo"))
    }

    func testCopyingKeepsFileDates() throws {
        try write(root + "/from/old.bin")
        let date = Date(timeIntervalSince1970: 1_500_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: root + "/from/old.bin")
        try Cleaner.copyAndVerify(root + "/from/old.bin", into: root + "/to", stop: LockedFlag()) { _ in }
        let copied = try FileManager.default.attributesOfItem(atPath: root + "/to/old.bin")[.modificationDate] as? Date
        XCTAssertEqual(copied, date)
    }

    func testCopyingStopsWhenTheSourceIsReplacedDuringTheCopy() throws {
        let source = root + "/from/changing.bin"
        try write(source, String(repeating: "original", count: 4096))
        let replaced = LockedFlag()
        XCTAssertThrowsError(
            try Cleaner.copyAndVerify(source, into: root + "/to", stop: LockedFlag()) { _ in
                guard !replaced.value else { return }
                replaced.value = true
                try? Data(repeating: 7, count: 17).write(to: URL(fileURLWithPath: source))
            })
        XCTAssertTrue(replaced.value)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/to/changing.bin"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source))
    }

    func testCopyingNeverReplacesADifferentFile() throws {
        try write(root + "/from/ep.mkv", "the original")
        try write(root + "/to/ep.mkv", "something else")
        XCTAssertThrowsError(try Cleaner.copyAndVerify(root + "/from/ep.mkv", into: root + "/to", stop: LockedFlag()) { _ in })
        XCTAssertEqual(try String(contentsOfFile: root + "/to/ep.mkv", encoding: .utf8), "something else")
    }

    func testTheSameFileAlreadyThereIsFine() throws {
        try write(root + "/from/ep.mkv", "same")
        try write(root + "/to/ep.mkv", "same")
        XCTAssertNoThrow(try Cleaner.copyAndVerify(root + "/from/ep.mkv", into: root + "/to", stop: LockedFlag()) { _ in })
    }

    func testStoppingLeavesNoPartLeftUnderARealName() throws {
        try write(root + "/from/big.bin", String(repeating: "y", count: 20 << 20))
        let stop = LockedFlag()
        stop.value = true
        XCTAssertThrowsError(try Cleaner.copyAndVerify(root + "/from/big.bin", into: root + "/to", stop: stop) { _ in })
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/to/big.bin"))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root + "/to").isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/from/big.bin"))
    }

    /// A lock copied onto the partial copy kept it from getting its name, and from being removed.
    func testALockedFileIsCopiedAndTheCopyIsLocked() throws {
        try write(root + "/from/master.mov", "the master")
        XCTAssertEqual(setxattr(root + "/from/master.mov", "com.example.tag", "red", 3, 0, 0), 0)
        XCTAssertEqual(chflags(root + "/from/master.mov", UInt32(UF_IMMUTABLE)), 0)
        try Cleaner.copyAndVerify(root + "/from/master.mov", into: root + "/to", stop: LockedFlag()) { _ in }
        XCTAssertEqual(try String(contentsOfFile: root + "/to/master.mov", encoding: .utf8), "the master")
        XCTAssertTrue(isLocked(root + "/to/master.mov"), "the copy is locked as the original was")
        XCTAssertEqual(attribute("com.example.tag", of: root + "/to/master.mov"), "red")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root + "/to"), ["master.mov"], "and no partial copy is left")
        XCTAssertTrue(isLocked(root + "/from/master.mov"))
    }

    /// The lock goes on a folder after what's in it, and a second try finds everything there.
    func testALockedFolderIsCopiedWithWhatsInIt() throws {
        try write(root + "/from/Masters/reel.mov", "reel")
        try write(root + "/from/Masters/Stills/one.tif", "still")
        XCTAssertEqual(chflags(root + "/from/Masters/Stills", UInt32(UF_IMMUTABLE)), 0)
        XCTAssertEqual(chflags(root + "/from/Masters", UInt32(UF_IMMUTABLE)), 0)
        try Cleaner.copyAndVerify(root + "/from/Masters", into: root + "/to", stop: LockedFlag()) { _ in }
        XCTAssertEqual(try String(contentsOfFile: root + "/to/Masters/Stills/one.tif", encoding: .utf8), "still")
        XCTAssertEqual(try String(contentsOfFile: root + "/to/Masters/reel.mov", encoding: .utf8), "reel")
        XCTAssertTrue(isLocked(root + "/to/Masters"))
        XCTAssertTrue(isLocked(root + "/to/Masters/Stills"))
        XCTAssertNoThrow(try Cleaner.copyAndVerify(root + "/from/Masters", into: root + "/to", stop: LockedFlag()) { _ in }, "a second try")
    }

    /// The same for a rule against deleting: on the partial copy it forbids the rename that finishes it.
    func testAFileNobodyMayDeleteIsCopiedWithItsRule() throws {
        try write(root + "/from/keep.mov", "keep")
        try forbidDeleting(root + "/from/keep.mov")
        try Cleaner.copyAndVerify(root + "/from/keep.mov", into: root + "/to", stop: LockedFlag()) { _ in }
        XCTAssertEqual(try String(contentsOfFile: root + "/to/keep.mov", encoding: .utf8), "keep")
        XCTAssertEqual(rules(on: root + "/to/keep.mov")?.contains("deny:delete"), true)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root + "/to"), ["keep.mov"])
    }

    func testAFileWithoutRulesGetsNone() throws {
        try write(root + "/from/plain.mov", "plain")
        try Cleaner.copyAndVerify(root + "/from/plain.mov", into: root + "/to", stop: LockedFlag()) { _ in }
        XCTAssertNil(rules(on: root + "/to/plain.mov"))
        XCTAssertFalse(isLocked(root + "/to/plain.mov"))
    }

    func testACopyDoesNotUnlockOrRemoveAnUnrelatedSibling() throws {
        try write(root + "/from/master.mov", "the master")
        try write(root + "/to/master.mov.headroom-partial", "half of it")
        try forbidDeleting(root + "/to/master.mov.headroom-partial")
        XCTAssertEqual(chflags(root + "/to/master.mov.headroom-partial", UInt32(UF_IMMUTABLE)), 0)
        try Cleaner.copyAndVerify(root + "/from/master.mov", into: root + "/to", stop: LockedFlag()) { _ in }
        XCTAssertEqual(try String(contentsOfFile: root + "/to/master.mov", encoding: .utf8), "the master")
        XCTAssertTrue(isLocked(root + "/to/master.mov.headroom-partial"))
        XCTAssertEqual(try String(contentsOfFile: root + "/to/master.mov.headroom-partial", encoding: .utf8), "half of it")
    }

    func testACopyDoesNotRemoveAFolderAtTheOldTemporaryPath() throws {
        try write(root + "/from/movie", "movie")
        try write(root + "/to/movie.headroom-partial/kept", "keep me")
        try Cleaner.copyAndVerify(root + "/from/movie", into: root + "/to", stop: LockedFlag()) { _ in }
        XCTAssertEqual(try String(contentsOfFile: root + "/to/movie.headroom-partial/kept", encoding: .utf8), "keep me")
    }

    /// A disk that holds no attributes (exFAT, FAT) still takes a lock, with the permissions.
    func testALockedFileOnADiskThatHoldsNoAttributes() throws {
        guard let base = ProcessInfo.processInfo.environment["HEADROOM_PLAIN_DISK"] else {
            throw XCTSkip("set HEADROOM_PLAIN_DISK to a folder on an exFAT or FAT disk")
        }
        // In a folder of its own there, which the end of the test unlocks and removes like any other.
        try? FileManager.default.removeItem(atPath: root)
        root = URL(fileURLWithPath: base).resolvingSymlinksInPath().path + "/HeadroomTests-" + UUID().uuidString
        Cleaner.onlyInside = root
        try write(root + "/from/master.mov", "the master")
        let date = Date(timeIntervalSince1970: 1_500_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: root + "/from/master.mov")
        XCTAssertEqual(setxattr(root + "/from/master.mov", "com.example.tag", "red", 3, 0, 0), 0)
        XCTAssertEqual(chflags(root + "/from/master.mov", UInt32(UF_IMMUTABLE)), 0)
        try Cleaner.copyAndVerify(root + "/from/master.mov", into: root + "/to", stop: LockedFlag()) { _ in }
        XCTAssertEqual(try String(contentsOfFile: root + "/to/master.mov", encoding: .utf8), "the master")
        XCTAssertTrue(isLocked(root + "/to/master.mov"))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: root + "/to/master.mov")[.modificationDate] as? Date, date)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root + "/to"), ["master.mov"], "no partial copy, and no ._ file")
    }

    /// A folder's tags, its icon and its rules are attributes of the folder itself.
    func testAFolderKeepsItsTagsIconAndRules() throws {
        try write(root + "/from/Project/notes.txt", "notes")
        // The Finder's own record of a folder: 32 bytes, one bit of which says it has an icon of its own.
        var finderInfo = [UInt8](repeating: 0, count: 32)
        finderInfo[8] = 0x04
        XCTAssertEqual(setxattr(root + "/from/Project", "com.apple.FinderInfo", &finderInfo, 32, 0, 0), 0)
        XCTAssertEqual(setxattr(root + "/from/Project", "com.example.tag", "red", 3, 0, 0), 0)
        try forbidDeleting(root + "/from/Project")
        try Cleaner.copyAndVerify(root + "/from/Project", into: root + "/to", stop: LockedFlag()) { _ in }
        XCTAssertEqual(attribute("com.example.tag", of: root + "/to/Project"), "red")
        var copied = [UInt8](repeating: 0, count: 32)
        XCTAssertEqual(getxattr(root + "/to/Project", "com.apple.FinderInfo", &copied, 32, 0, 0), 32)
        XCTAssertEqual(copied, finderInfo)
        XCTAssertEqual(rules(on: root + "/to/Project")?.contains("deny:delete"), true)
        XCTAssertEqual(try String(contentsOfFile: root + "/to/Project/notes.txt", encoding: .utf8), "notes")
    }

    /// Why a copy failed is what the list says, so it has to be the real reason.
    func testAFolderThatCantBeWrittenToSaysSo() throws {
        try write(root + "/from/ep.mkv", "episode")
        try FileManager.default.createDirectory(atPath: root + "/to", withIntermediateDirectories: true)
        XCTAssertEqual(chmod(root + "/to", 0o555), 0)
        XCTAssertThrowsError(try Cleaner.copyAndVerify(root + "/from/ep.mkv", into: root + "/to", stop: LockedFlag()) { _ in }) { error in
            XCTAssertEqual(code(of: error), .EACCES, "\(error)")
        }
    }

    func testAFileThatCantBeReadSaysSo() throws {
        try write(root + "/from/ep.mkv", "episode")
        XCTAssertEqual(chmod(root + "/from/ep.mkv", 0), 0)
        XCTAssertThrowsError(try Cleaner.copyAndVerify(root + "/from/ep.mkv", into: root + "/to", stop: LockedFlag()) { _ in }) { error in
            XCTAssertEqual(code(of: error), .EACCES, "\(error)")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root + "/to"), [], "and nothing is left where it was going")
    }

    func testAFileThatHasGoneSaysSo() throws {
        try FileManager.default.createDirectory(atPath: root + "/from", withIntermediateDirectories: true)
        XCTAssertThrowsError(try Cleaner.copyAndVerify(root + "/from/gone.mkv", into: root + "/to", stop: LockedFlag()) { _ in }) { error in
            XCTAssertEqual(code(of: error), .ENOENT, "\(error)")
        }
    }

    func testChecksFindWhatsGone() {
        let item = PlanItem(id: "a", title: "a", note: "", tierRaw: Tier.rebuilds.rawValue, paths: [root + "/nothing-here"])
        let result = PlanChecks.run(items: [item], trueBytes: [:], otherCopy: [:], runningApps: [])
        XCTAssertEqual(result["a"]?.isGone, true)
    }

    func testChecksFindAnOpenApp() throws {
        try write(root + "/Thing.app/Contents/x")
        let item = PlanItem(id: "a", title: "a", note: "", tierRaw: Tier.yourCall.rawValue, paths: [root + "/Thing.app"], bundleID: "com.maker.thing")
        let result = PlanChecks.run(
            items: [item], trueBytes: [:], otherCopy: [:], runningApps: [PlanChecks.RunningApp(bundleID: "com.maker.thing", name: "Thing")])
        XCTAssertEqual(result["a"]?.canGo, false)
        XCTAssertEqual(result["a"]?.problems.contains(.appOpen(name: "Thing", bundleID: "com.maker.thing")), true)
    }

    func testChecksSeeWhatChangedAfterPlanning() throws {
        try write(root + "/project/file")
        var item = PlanItem(id: "a", title: "a", note: "", tierRaw: Tier.yourCall.rawValue, paths: [root + "/project"], byHand: true)
        item.addedAt = Date().addingTimeInterval(-3600)
        var result = PlanChecks.run(items: [item], trueBytes: [:], otherCopy: [:], runningApps: [])
        XCTAssertEqual(result["a"]?.problems.contains { if case .changed = $0 { return true } else { return false } }, true)
        XCTAssertEqual(result["a"]?.canGo, false)
        // You saw that, and still want it gone.
        item.acceptedChange = Date().addingTimeInterval(10)
        result = PlanChecks.run(items: [item], trueBytes: [:], otherCopy: [:], runningApps: [])
        XCTAssertEqual(result["a"]?.problems.contains { if case .changed = $0 { return true } else { return false } }, false)
    }

    func testSomethingRunningFromAFolderIsYoursToOverrule() throws {
        // A real program, running from inside the folder, as a tool that brings its own runtime does.
        try FileManager.default.createDirectory(atPath: root + "/tool/bin", withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/bin/sleep", toPath: root + "/tool/bin/helper")
        let running = Process()
        running.executableURL = URL(fileURLWithPath: root + "/tool/bin/helper")
        running.arguments = ["30"]
        try running.run()
        defer { running.terminate() }

        guard let real = realpath(root + "/tool", nil) else { return XCTFail("no path") }
        defer { free(real) }
        var item = PlanItem(id: "a", title: "a", note: "", tierRaw: Tier.yourCall.rawValue, paths: [String(cString: real)])
        var check = PlanChecks.run(items: [item], trueBytes: [:], otherCopy: [:], runningApps: [])["a"]
        XCTAssertEqual(check?.canGo, false)
        XCTAssertEqual(check?.problems.first { if case .inUse = $0 { return true } else { return false } }?.text, "helper is running from here.")
        XCTAssertEqual(check?.heldPaths, [String(cString: real)])

        // You saw that, and still want it gone.
        item.acceptedInUseAt = Date()
        check = PlanChecks.run(items: [item], trueBytes: [:], otherCopy: [:], runningApps: [])["a"]
        XCTAssertEqual(check?.problems.contains { if case .inUse = $0 { return true } else { return false } }, false)
        XCTAssertEqual(check?.heldPaths, [])

        // Saying so a while ago doesn't count for whatever is using it now.
        item.acceptedInUseAt = Date().addingTimeInterval(-PlanItem.acceptingInUseLasts - 1)
        check = PlanChecks.run(items: [item], trueBytes: [:], otherCopy: [:], runningApps: [])["a"]
        XCTAssertEqual(check?.canGo, false)
    }

    func testADotNameShowsInTheTrash() throws {
        // Standing in for the Trash, which macOS has moved these into.
        try write(root + "/Trash/.tool/file")
        XCTAssertEqual(Cleaner.visibleInTrash(root + "/Trash/.tool"), root + "/Trash/tool")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/Trash/tool/file"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/Trash/.tool"))
        // Something else with that name is already there, and it stays as it is.
        try write(root + "/Trash/.tool/other")
        XCTAssertEqual(Cleaner.visibleInTrash(root + "/Trash/.tool"), root + "/Trash/tool 2")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/Trash/tool/file"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/Trash/tool 2/other"))
        // A file keeps its extension when it needs a number.
        try write(root + "/Trash/notes.txt")
        try write(root + "/Trash/.notes.txt")
        XCTAssertEqual(Cleaner.visibleInTrash(root + "/Trash/.notes.txt"), root + "/Trash/notes 2.txt")
        // Nothing to do for a name you can already see.
        try write(root + "/Trash/plain")
        XCTAssertEqual(Cleaner.visibleInTrash(root + "/Trash/plain"), root + "/Trash/plain")
    }

    func testSeveralProgramsUsingAFolderAreCounted() {
        XCTAssertEqual(CheckProblem.inUse(process: "node", pid: 1, others: 43, runFromHere: true).text, "node and 43 more are running from here.")
        XCTAssertEqual(CheckProblem.inUse(process: "Preview", pid: 1).text, "Preview has a file open here.")
        XCTAssertEqual(CheckProblem.inUse(process: "Preview", pid: 1, others: 1).text, "Preview and 1 more have files open here.")
    }

    func testAMissingDiskKeepsItPlanned() throws {
        try write(root + "/thing")
        let item = PlanItem(
            id: "a", title: "a", note: "", tierRaw: Tier.yourCall.rawValue, paths: [root + "/thing"],
            step: .move(folder: "/Volumes/NoSuchDiskHere/Media"))
        let result = PlanChecks.run(items: [item], trueBytes: [:], otherCopy: [:], runningApps: [])
        XCTAssertEqual(result["a"]?.problems.contains(.diskMissing("NoSuchDiskHere")), true)
        XCTAssertEqual(result["a"]?.canGo, false)
    }

    func testGettingNothingBackIsSaidOutLoud() throws {
        try write(root + "/thing")
        let item = PlanItem(id: "a", title: "a", note: "", tierRaw: Tier.rebuilds.rawValue, paths: [root + "/thing"])
        let result = PlanChecks.run(
            items: [item], trueBytes: ["a": 100], otherCopy: ["a": (title: "~/Downloads/x", bytes: 5_000_000_000)], runningApps: [])
        XCTAssertEqual(result["a"]?.problems.contains(.noGain(other: "~/Downloads/x")), true)
        // It doesn't stop you, because removing it from the library may be exactly what you wanted.
        XCTAssertFalse(CheckProblem.noGain(other: "x").holdsBack)
    }
}

final class FinderAskTests: XCTestCase {
    func testWhatTheFinderSaysIsUnderstood() {
        XCTAssertEqual(FinderAsk.failure(from: "0:40: execution error: Not authorized to send Apple events to Finder. (-1743)\n"), .notAllowed)
        XCTAssertEqual(FinderAsk.failure(from: "1:2: execution error: Finder got an error: User canceled. (-128)"), .cancelled)
        XCTAssertEqual(FinderAsk.failure(from: "execution error: The folder can't be found. (-1728)\n"), .failed("The folder can't be found."))
        XCTAssertEqual(
            FinderAsk.failure(from: "0:9: execution error: Finder got an error: The file “Stuck” is locked (for now). (-45)\n"),
            .failed("The file “Stuck” is locked (for now)."))
    }

    func testEveryFailureSaysWhyInWords() {
        let failures: [Error] = [
            FinderAsk.Failure.notAllowed, FinderAsk.Failure.cancelled, FinderAsk.Failure.failed("x"), Cleaner.Failure.notAllowed,
            Cleaner.Failure.wouldOverwrite("/a"), Cleaner.Failure.copyDidNotMatch("/a"), Cleaner.Failure.sameFile, Cleaner.Failure.stopped,
            NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError),
        ]
        for failure in failures {
            guard case .couldntGo(let why, _) = Cleaner.whyItFailed(failure) else { return XCTFail("\(failure) has no reason") }
            XCTAssertFalse(why.isEmpty)
        }
        XCTAssertEqual(
            Cleaner.whyItFailed(FinderAsk.Failure.notAllowed), .couldntGo("Headroom isn't allowed to control the Finder.", askSettings: true))
    }

    func testWhatFailedWaitsForYouToSayTryAgain() {
        XCTAssertTrue(CheckProblem.couldntGo("why", askSettings: false).holdsBack)
        XCTAssertFalse(CheckProblem.needsPassword.holdsBack, "A password is only something to know about. It still goes.")
    }

    func testSomethingNotYoursToMoveSaysItWillAskForAPassword() throws {
        // Somewhere the rules allow things to go from: nothing outside your home, your apps and other disks ever can.
        let root = NSHomeDirectory() + "/Library/Caches/HeadroomTests-" + UUID().uuidString
        let locked = root + "/Locked.app"
        try FileManager.default.createDirectory(atPath: locked, withIntermediateDirectories: true)
        chmod(locked, 0o555)
        defer {
            chmod(locked, 0o755)
            try? FileManager.default.removeItem(atPath: root)
        }
        let item = PlanItem(id: "a", title: "Locked", note: "", tierRaw: Tier.yourCall.rawValue, paths: [locked], step: .uninstall, lastKnownBytes: 1)
        let check = PlanChecks.run(items: [item], trueBytes: ["a": 1], otherCopy: [:], runningApps: [])["a"]
        XCTAssertEqual(check?.problems, [.needsPassword])
        XCTAssertEqual(check?.canGo, true)
    }

    func testAReadOnlyFileInYourOwnFolderMovesWithoutAPassword() throws {
        // Model caches keep their files read-only. That doesn't stop them being moved.
        let root = NSTemporaryDirectory() + "headroom-ro-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        defer {
            chmod(root, 0o755)
            try? FileManager.default.removeItem(atPath: root)
        }
        let file = root + "/weights.bin"
        FileManager.default.createFile(atPath: file, contents: Data([1]))
        chmod(file, 0o444)
        XCTAssertFalse(Cleaner.takesPassword(file))
        XCTAssertFalse(Cleaner.takesPassword(root))
        chmod(root, 0o555)
        XCTAssertTrue(Cleaner.takesPassword(file), "Its folder can't be changed")
        XCTAssertTrue(Cleaner.takesPassword(root), "A folder has to be writable itself to get a new parent")
    }
}
