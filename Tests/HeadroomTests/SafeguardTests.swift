import Darwin
@_spi(Diagnostics) import SunburstKit
import XCTest

@testable import Headroom

/// What went wrong once in what's protected, saved, copied, undone and asked of other programs. Everything happens in a
/// folder of its own.
final class SafeguardTests: XCTestCase {
    private var root = ""
    private var previousLimit: String?

    override func setUpWithError() throws {
        // In the home folder's caches, as the backup tests do: Backup only handles places Headroom would let go.
        root = NSHomeDirectory() + "/Library/Caches/HeadroomTests-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        previousLimit = Cleaner.onlyInside
        Cleaner.onlyInside = root
        let listings = DriveListings.folder
        DriveListings.folder = URL(fileURLWithPath: root + "/listings")
        addTeardownBlock { DriveListings.folder = listings }
    }

    override func tearDownWithError() throws {
        Saves.flush()
        try? FileManager.default.removeItem(atPath: root)
        Cleaner.onlyInside = previousLimit
    }

    @discardableResult
    private func file(_ path: String, bytes: Int = 5_000, seed: UInt8 = 7) throws -> String {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        var data = Data(count: bytes)
        for i in stride(from: 0, to: bytes, by: 4096) { data[i] = UInt8(truncatingIfNeeded: i / 4096) &+ seed }
        try data.write(to: URL(fileURLWithPath: path))
        return path
    }

    private func driveAt(_ path: String) throws -> DriveInfo {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return DriveInfo(
            name: "Spare", mountPath: path, uuid: Cleaner.diskID(of: path) ?? "x", fileSystem: "apfs", capacity: 2_000_000_000_000,
            free: 1_000_000_000_000, isInternal: false, isReadOnly: false, isBoot: false)
    }

    private func attribute(_ name: String, of path: String) -> Data? {
        let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return nil }
        var value = Data(count: size)
        return value.withUnsafeMutableBytes({ getxattr(path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }) == size ? value : nil
    }

    private func picked(_ path: String, step: PlanStep = .trash) -> PlanItem {
        PlanItem(
            id: PlanItem.id(pickedByHand: path), title: (path as NSString).lastPathComponent, note: "", tierRaw: Tier.yourCall.rawValue,
            paths: [path], step: step, byHand: true, lastKnownBytes: 1)
    }

    // MARK: Protected folders

    func testProtectedFoldersAreProtectedInAnyLetterCase() {
        let home = NSHomeDirectory()
        for path in [
            "/Documents", "/documents", "/DOCUMENTS", "/.ssh", "/.SSH/id_ed25519", "/Library", "/library", "/library/keychains/login.keychain-db",
            "/library/mail", "/Pictures/Photos Library.PHOTOSLIBRARY",
        ] {
            XCTAssertFalse(Safety.canTrash(home + path), path)
        }
        XCTAssertTrue(Safety.canTrash(home + "/Documents/something.pdf"))
    }

    func testAnAgentCantSelectAProtectedFolderByAnotherSpelling() {
        let home = NSHomeDirectory()
        let disk = FakeDisk(root: home)
        disk.file(home + "/Documents/something.pdf", 5_000_000)
        disk.file(home + "/Library/Something/x.bin", 5_000_000)
        disk.finish()
        for path in ["~/Documents", "~/documents", "~/Library/keychains", "~/library/Mail", "~/library"] {
            var plan = PlanList()
            _ = AgentPicks.select([path], in: disk.tree, plan: &plan, by: "test", reason: "test") { _ in "x" }
            XCTAssertTrue(plan.isEmpty, path)
        }
    }

    // MARK: Lists that are saved

    func testAChangeToAFilesAttributesDoesntStopSaving() throws {
        let url = URL(fileURLWithPath: root + "/plan.json")
        let store = SavedJSON<[String]>(url)
        XCTAssertTrue(store.saveNow(["one"]))
        for i in 2...3 {
            var value: UInt8 = 1
            XCTAssertEqual(setxattr(url.path, "com.example.\(i)", &value, 1, 0, 0), 0)
            store.save(["\(i)"]) { name in XCTFail("\(name) wasn't saved") }
            Saves.flush()
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(SavedJSON<[String]>(url).load(), ["3"])
    }

    func testAnotherCopySavingTheSameListIsNoConflict() throws {
        let url = URL(fileURLWithPath: root + "/plan.json")
        XCTAssertTrue(SavedJSON<[String]>(url).saveNow(["a"]))
        let old = SavedJSON<[String]>(url), new = SavedJSON<[String]>(url)
        let had = old.load(), has = new.load()
        // The copy an update replaces saves what it has as it quits.
        old.save(had ?? [])
        Saves.flush()
        new.save((has ?? []) + ["b"]) { name in XCTFail("\(name) wasn't saved") }
        Saves.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(SavedJSON<[String]>(url).load(), ["a", "b"])

        // One that did change it is still never overwritten.
        XCTAssertTrue(SavedJSON<[String]>(url).saveNow(["someone else's"]))
        XCTAssertFalse(new.saveNow(["a"]))
        XCTAssertEqual(SavedJSON<[String]>(url).load(), ["someone else's"])
    }

    // MARK: What goes with a file

    func testAMoveAndBackKeepsDatesIconAndComment() throws {
        let place = ProcessInfo.processInfo.environment["HEADROOM_PLAIN_DISK"].map { $0 + "/HeadroomTests-" + UUID().uuidString } ?? root + "/Drive"
        let previous = Cleaner.onlyInside
        if !place.hasPrefix(root) { Cleaner.onlyInside = nil }
        defer {
            Cleaner.onlyInside = previous
            try? FileManager.default.removeItem(atPath: place)
        }
        let source = try file(root + "/Mac/a.mov", bytes: 300_000)
        let born = Date(timeIntervalSince1970: 1_000_000_000), changed = Date(timeIntervalSince1970: 1_200_000_000)
        let kept: [String: Data] = [
            "com.apple.FinderInfo": Data([UInt8](repeating: 0, count: 8) + [0x04] + [UInt8](repeating: 0, count: 23)),
            "com.apple.ResourceFork": Data("an icon".utf8), "com.apple.metadata:kMDItemFinderComment": Data("a comment".utf8),
        ]
        for (name, value) in kept { XCTAssertEqual(value.withUnsafeBytes { setxattr(source, name, $0.baseAddress, value.count, 0, 0) }, 0, name) }
        try FileManager.default.setAttributes([.modificationDate: changed], ofItemAtPath: source)
        try FileManager.default.setAttributes([.creationDate: born], ofItemAtPath: source)
        func check(_ path: String, _ what: String) throws {
            let all = try FileManager.default.attributesOfItem(atPath: path)
            XCTAssertEqual((all[.creationDate] as? Date)?.timeIntervalSince1970 ?? 0, born.timeIntervalSince1970, accuracy: 2, what)
            XCTAssertEqual((all[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0, changed.timeIntervalSince1970, accuracy: 2, what)
        }
        let drive = try driveAt(place)
        let note = try XCTUnwrap(DriveMover.send(source, to: place + "/a.mov", drive: drive, move: true, stop: LockedFlag()) { _ in }.note)
        try check(place + "/a.mov", "on the drive")
        try FileManager.default.removeItem(atPath: source)
        _ = try DriveMover.bringBack(note, from: drive, stop: LockedFlag()) { _ in }
        try check(source, "back on the Mac")
        for (name, value) in kept { XCTAssertEqual(attribute(name, of: source), value, name) }

        // Free Up's Move.
        let other = try file(root + "/Mac/b.mov", bytes: 300_000)
        try FileManager.default.setAttributes([.modificationDate: changed], ofItemAtPath: other)
        try FileManager.default.setAttributes([.creationDate: born], ofItemAtPath: other)
        try Cleaner.copyAndVerify(other, into: place, stop: LockedFlag()) { _ in }
        try check(place + "/b.mov", "moved by Free Up")
    }

    func testAFileFromBefore1970IsntFromTheFuture() throws {
        let top = URL(fileURLWithPath: root + "/scan").resolvingSymlinksInPath().path
        try file(top + "/old/film.mov", bytes: 3 << 20)
        let times = [timespec(tv_sec: -1, tv_nsec: 0), timespec(tv_sec: -1, tv_nsec: 0)]
        XCTAssertEqual(utimensat(AT_FDCWD, top + "/old/film.mov", times, 0), 0)
        let facts = VolumeFacts(name: "Test", mountPath: top, capacity: 1 << 40, free: 1 << 39, isBoot: false)
        let scan = DiskScan(facts: facts, rules: RuleBook(homePath: NSHomeDirectory()), fullAccess: false)
        let done = expectation(description: "scan")
        Thread.detachNewThread {
            scan.run(mode: .full, threads: 2)
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        let film = try XCTUnwrap(scan.tree.find(path: top + "/old/film.mov"))
        // It counts from when it was put there, which is now, and never from a date still to come.
        XCTAssertLessThanOrEqual(TimeInterval(scan.tree.nodes[Int(film)].modTime), Date().timeIntervalSince1970 + 60)
        XCTAssertEqual(DriveListings.read(top)?.files["old/film.mov"]?.modified, 0)
    }

    // MARK: Drives

    /// A name keeps its form on APFS and is taken apart on exFAT and Mac OS Extended. It's one name all the same.
    func testAccentedNamesMatchHoweverTheyreStored() throws {
        for (onMac, onDrive) in [("Bl\u{00E5}tur", "Bla\u{030A}tur"), ("Bla\u{030A}tur", "Bl\u{00E5}tur"), ("caf\u{00E9}", "caf\u{00E9}")] {
            let place = root + "/" + UUID().uuidString
            let mac = place + "/Mac/Media", drive = place + "/Drive"
            // The system's own calls: `createDirectory` writes a form of its own.
            for (top, name) in [(mac, onMac), (drive, onDrive)] {
                try FileManager.default.createDirectory(atPath: top, withIntermediateDirectories: true)
                XCTAssertEqual(mkdir(top + "/" + name, 0o755), 0)
                try Data(count: 3_000_000).write(to: URL(fileURLWithPath: top + "/" + name + "/a.mkv"))
            }
            let disk = FakeDisk(root: place + "/Mac")
            disk.file(mac + "/" + onMac + "/a.mkv", 3_000_000, kind: .video)
            disk.finish()
            let pair = try XCTUnwrap(
                PairPicture.build(
                    real: disk.tree, macFolder: disk.node(mac), macPath: mac, drivePath: drive, driveName: "Spare", notes: [], ghosts: false))
            XCTAssertEqual(pair.macFiles.count, 1)
            XCTAssertTrue(
                pair.macFiles.allSatisfy { pair.backedUp.contains($0) }, "\(Array(onMac.utf8)) on the Mac, \(Array(onDrive.utf8)) on the drive")
        }
    }

    func testAPartLeftByACopyThatWasCutOffGoes() throws {
        let drive = root + "/Drive"
        let old = Date(timeIntervalSinceNow: -3_600)
        func part(_ name: String, _ date: Date) throws -> String {
            let path = try file(drive + "/Films/" + name)
            try FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: path)
            return path
        }
        let cutOff = try part("." + UUID().uuidString + PartFile.ext, old)
        let recent = try part("." + UUID().uuidString + PartFile.ext, Date())
        let written = try part("." + UUID().uuidString + PartFile.ext, old)
        let yours = try part(".notes" + PartFile.ext, old)
        try file(drive + "/Films/a.mkv", bytes: 2_000_000)
        let hold = PartFile.Hold(written)
        let read = try XCTUnwrap(DriveListings.read(drive))
        func names(_ paths: [String]) -> Set<String> { Set(paths.map { ($0 as NSString).lastPathComponent }) }
        XCTAssertEqual(names(read.cutOff), names([cutOff, recent, written]))
        withExtendedLifetime(hold) { PartFile.removeCutOff(read.cutOff + [yours]) }
        XCTAssertTrue(PathMath.isGone(cutOff))
        for path in [recent, written, yours] { XCTAssertFalse(PathMath.isGone(path), path) }
    }

    func testReadingADriveFindsWhatsThere() throws {
        let top = URL(fileURLWithPath: root + "/many").resolvingSymlinksInPath().path
        for folder in 0..<12 { for i in 0..<150 { try file(top + "/f\(folder)/file-\(i).txt", bytes: 100 + i) } }
        try file(top + "/f0/deep/er/film.mkv", bytes: 1_500_000)
        try FileManager.default.createSymbolicLink(atPath: top + "/f1/link", withDestinationPath: top + "/f0")
        let read = try XCTUnwrap(DriveListings.read(top))
        XCTAssertTrue(read.isWhole)
        XCTAssertEqual(read.files.count, 12 * 150 + 1)
        XCTAssertEqual(read.files["f3/file-7.txt"]?.size, 107)
        var info = stat()
        XCTAssertEqual(lstat(top + "/f0/deep/er/film.mkv", &info), 0)
        XCTAssertEqual(
            read.files["f0/deep/er/film.mkv"],
            DriveListing.File(size: 1_500_000, allocated: UInt64(info.st_blocks) * 512, modified: UInt32(info.st_mtimespec.tv_sec)))
    }

    @MainActor
    func testAFailedFileDoesntChangeTheSpeed() async throws {
        let gb: UInt64 = 1_000_000_000
        let job = DriveJob(
            kind: .move, title: "t", driveName: "d", entries: (0..<3).map { DriveJob.Entry(id: "\($0)", title: "\($0)", bytes: 20 * gb) })
        job.begin(0)
        for step in 1...3 {
            try await Task.sleep(for: .milliseconds(550))
            job.progress(0, phase: .copying, bytes: UInt64(step) * 110_000_000, of: 20 * gb)
        }
        let before = job.speed
        XCTAssertGreaterThan(before, 0)
        job.finish(0, .failed("in use"))
        job.begin(1)
        for step in 1...3 {
            try await Task.sleep(for: .milliseconds(550))
            job.progress(1, phase: .copying, bytes: UInt64(step) * 110_000_000, of: 20 * gb)
        }
        XCTAssertLessThan(job.speed, before * 3, "the 20 GB that weren't read aren't speed")
        XCTAssertFalse(job.endedEarly)
        job.end()
        XCTAssertTrue(job.endedEarly)
    }

    // MARK: Undo and the Trash

    /// The link that took a copy's place goes back when the copy can't.
    func testAnUndoThatFailsLeavesTheLink() throws {
        let kept = try file(root + "/kept.bin"), original = root + "/Locked/copy.bin", trash = root + "/Trash/copy.bin"
        try file(trash)
        try FileManager.default.createDirectory(atPath: root + "/Locked", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: original, withDestinationPath: kept)
        let thing = CleanedThing(
            itemID: "x", title: "copy.bin", original: original, inTrash: trash, bytes: 5_000, identity: Cleaner.identity(of: trash), linkedTo: kept)
        // A copy that can't leave the Trash.
        XCTAssertEqual(chflags(trash, UInt32(UF_IMMUTABLE)), 0)
        XCTAssertThrowsError(try Cleaner.putBack(thing))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: original), kept)
        XCTAssertEqual(chflags(trash, 0), 0)
        try Cleaner.putBack(thing)
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: original))
        XCTAssertTrue(FileManager.default.fileExists(atPath: original))
    }

    func testSomethingElseWithTheNameStaysInTheTrash() throws {
        let trash = root + "/.Trash"
        let was = try file(trash + "/a.bin"), same = try file(trash + "/b.bin")
        let ids = Dictionary(uniqueKeysWithValues: [was, same].compactMap { path in Cleaner.identity(of: path).map { (path, $0) } })
        // Kept until the new one is there, so it can't have the same number.
        try FileManager.default.moveItem(atPath: was, toPath: root + "/elsewhere.bin")
        try file(was, seed: 9)
        XCTAssertEqual(Cleaner.deleteFromTrash([was, same], identities: ids), 0)
        XCTAssertFalse(PathMath.isGone(was))
        XCTAssertTrue(PathMath.isGone(same))
    }

    /// A scripted check may only act on its own disk, and a link there can point out of it.
    func testAScriptedCopyDoesntFollowALinkOut() throws {
        let disk = root + "/disk"
        try file(root + "/private.txt")
        try FileManager.default.createDirectory(atPath: disk + "/out", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: disk + "/link", withDestinationPath: root)
        Cleaner.onlyInside = disk
        defer { Cleaner.onlyInside = root }
        XCTAssertThrowsError(try Cleaner.copyAndVerify(disk + "/link/private.txt", into: disk + "/out", stop: LockedFlag()) { _ in })
        XCTAssertThrowsError(try Cleaner.copyAndVerify(try file(disk + "/a.txt"), into: disk + "/link", stop: LockedFlag()) { _ in })
        XCTAssertTrue(PathMath.isGone(disk + "/out/private.txt"))
        XCTAssertTrue(PathMath.isGone(root + "/a.txt"))
        try Cleaner.copyAndVerify(disk + "/a.txt", into: disk + "/out", stop: LockedFlag()) { _ in }
        XCTAssertFalse(PathMath.isGone(disk + "/out/a.txt"))
    }

    // MARK: Git

    private func git(_ arguments: String..., in path: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: try XCTUnwrap(Git.tool))
        process.arguments = ["-C", path, "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
    }

    /// Looking at a project runs nothing that its own settings name.
    func testAProjectsOwnSettingsRunNoProgram() throws {
        try XCTSkipUnless(Git.isAvailable)
        let work = root + "/work", remote = root + "/remote.git", ran = root + "/ran.txt", script = root + "/program.sh"
        for folder in [work, remote] { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        try "#!/bin/sh\necho ran >> '\(ran)'\nexit 1\n".write(toFile: script, atomically: true, encoding: .utf8)
        XCTAssertEqual(chmod(script, 0o755), 0)
        try git("init", "--bare", in: remote)
        try git("init", "-b", "main", in: work)
        try file(work + "/a.txt")
        try git("add", ".", in: work)
        try git("commit", "-m", "first", in: work)
        try git("remote", "add", "origin", remote, in: work)
        try git("push", "-u", "origin", "main", in: work)
        let later = Date().addingTimeInterval(TimeInterval(Advisors.projectQuietDays + 1) * 86_400)
        XCTAssertEqual(Git.read(work, now: later)?.isClean, true, "an ordinary project is read in full")

        for (name, value) in [("core.fsmonitor", script), ("gpg.program", script), ("log.showSignature", "true"), ("core.hooksPath", root)] {
            try git("config", name, value, in: work)
        }
        let watched = try XCTUnwrap(Git.read(work, now: later))
        XCTAssertFalse(watched.isClean, "and one with a program of its own isn't suggested")
        try git("config", "--unset", "core.fsmonitor", in: work)
        XCTAssertEqual(Git.read(work, now: later)?.isClean, true)

        // A filter runs once a file's date no longer matches the index, as after unpacking.
        try "*.txt filter=x\n".write(toFile: work + "/.git/info/attributes", atomically: true, encoding: .utf8)
        try git("config", "filter.x.clean", script, in: work)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -5_000)], ofItemAtPath: work + "/a.txt")
        XCTAssertEqual(Git.read(work, now: later)?.isClean, false)
        XCTAssertTrue(PathMath.isGone(ran), "none of them ran")

        // Git LFS, set up in the project, is no reason to leave it out.
        try git("config", "--unset", "filter.x.clean", in: work)
        try git("config", "filter.lfs.clean", "git-lfs clean -- %f", in: work)
        XCTAssertTrue(Git.namesNoPrograms(work))
    }

    // MARK: The ring

    /// A file too small to have a piece lights what holds it, and the rest of the ring steps back.
    @MainActor
    func testPointingAtSomethingTooSmallToDrawShows() throws {
        let base = "/Volumes/Fake", disk = FakeDisk(root: "/Volumes/Fake")
        for top in ["Movies", "Library", "Projects"] { for f in 0..<12 { disk.file("\(base)/\(top)/F\(f)/file.bin", 7_000_000_000) } }
        disk.file(base + "/Library/Caches/com.example.app/data.bin", 300_000)
        disk.finish()
        let small = disk.node(base + "/Library/Caches/com.example.app/data.bin")
        let layout = RingLayout.build(tree: disk.tree, focus: 0, colorer: { _ in SIMD3(0.7, 0.5, 0.4) })
        XCTAssertNil(layout.piece(of: small))
        let engine = SunburstEngine(reducesMotion: { true })
        try XCTSkipUnless(engine.canDraw)
        engine.apply(layout, .instant)
        func picture(_ light: RingEmphasis?) throws -> [UInt8] {
            engine.setEmphasis(light)
            engine.settle()
            return [UInt8](try XCTUnwrap(engine.picture(width: 300, height: 300, scale: 1, dithered: false)?.dataProvider?.data as Data?))
        }
        let rest = try picture(nil)
        let lit = try picture(layout.emphasis(lighting: [small], in: disk.tree, gathered: .held))
        let changed = zip(rest, lit).filter { abs(Int($0) - Int($1)) > 12 }.count
        XCTAssertGreaterThan(changed, rest.count / 50)
    }

    // MARK: Long lists

    func testAddingAndTakingBackManyIsTheSameAsOneByOne() {
        let folder = "/Users/me/Pictures"
        let start = [picked(folder + "/Trip"), picked("/Users/me/Movies/a.mov", step: .move(folder: "/Volumes/Spare"))]
        var new = (0..<40).map { picked(folder + "/Export \($0 % 3)/IMG_\($0).jpg") }
        new += [
            picked(folder + "/Trip/1.jpg"), picked("/Users/me/Movies"), picked(folder + "/Export 1"), picked(folder + "/Export 10/a.jpg"),
            picked(folder + "/Export 2/IMG_2.jpg"),
        ]
        var together = PlanList(), apart = PlanList()
        for item in start {
            together.add(item)
            apart.add(item)
        }
        together.add(contentsOf: new)
        for item in new { apart.add(item) }
        XCTAssertEqual(together, apart)
        let back = [folder + "/Export 0/IMG_0.jpg", folder + "/Trip/2.jpg", folder + "/Export 1/IMG_1.jpg", "/Users/me/Movies/a.mov", "/nowhere"]
        together.takeBack(contentsOf: back)
        for path in back { apart.takeBack(path) }
        XCTAssertEqual(together, apart)
    }

    func testThousandsOfFilesAreAddedQuickly() {
        let new = (0..<20_000).map { picked("/Users/me/Pictures/Export \($0 / 100)/IMG_\($0).jpg") }
        var plan = PlanList()
        let began = Date()
        plan.add(contentsOf: new)
        plan.takeBack(contentsOf: new.prefix(10_000).flatMap(\.paths))
        XCTAssertEqual(plan.count, 10_000)
        XCTAssertLessThan(Date().timeIntervalSince(began), 10, "one by one this takes minutes")
    }

    /// Each move fits by itself, and together they don't.
    func testMovesToOneDiskAreCountedTogether() throws {
        guard let disk = ProcessInfo.processInfo.environment["HEADROOM_PLAIN_DISK"], disk.hasPrefix("/Volumes/") else {
            throw XCTSkip("set HEADROOM_PLAIN_DISK to a small exFAT or FAT disk in /Volumes")
        }
        let free = try XCTUnwrap(VolumeFacts.read(path: disk)).free
        try XCTSkipIf(free > 1 << 30, "this writes most of what's free on the disk to the Mac")
        let items = try (0..<3).map { i in picked(try file(root + "/big\(i).bin", bytes: Int(free) / 5 * 2), step: .move(folder: disk + "/Spare")) }
        let checks = PlanChecks.run(items: items, trueBytes: [:], otherCopy: [:], runningApps: [])
        let short = items.map { item in
            checks[item.id]?.problems.contains { if case .noRoom = $0 { true } else { false } } ?? false
        }
        XCTAssertEqual(short, [false, false, true])
    }
}
