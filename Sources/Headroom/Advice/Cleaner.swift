import CryptoKit
import Darwin
import Foundation

/// Some things only the Finder may move. macOS keeps apps to itself, and what belongs to the system takes a password, which
/// the Finder asks for when it has to. The first time, macOS asks whether Headroom may ask the Finder at all. Only `Cleaner`
/// calls this, after its own checks.
enum FinderAsk {
    enum Failure: Error, Equatable {
        case notAllowed
        case cancelled
        case failed(String)
    }

    /// Says where it ended up.
    fileprivate static func moveToTrash(_ path: String, stop: LockedFlag?) throws -> String {
        var place = try run(
            [
                "on run argv",
                "set thing to POSIX file (item 1 of argv) as alias",
                "with timeout of 600 seconds",
                "tell application \"Finder\" to set place to (delete thing) as alias",
                "end timeout",
                "return POSIX path of place",
                "end run",
            ], [path], stop: stop)
        // A package is a folder, and its path comes back like one.
        if place.count > 1, place.hasSuffix("/") { place.removeLast() }
        return place
    }

    fileprivate static func move(_ path: String, into folder: String, named name: String) throws {
        _ = try run(
            [
                "on run argv",
                "set thing to POSIX file (item 1 of argv) as alias",
                "set destination to POSIX file (item 2 of argv) as alias",
                "with timeout of 600 seconds",
                "tell application \"Finder\"",
                "set moved to move thing to destination",
                // The Trash may have renamed it, if it already held something with the same name.
                "set name of moved to (item 3 of argv)",
                "end tell",
                "end timeout",
                "end run",
            ], [path, folder, name])
    }

    /// Waits on its own thread, so a password box never holds up the window.
    private static func run(_ lines: [String], _ arguments: [String], stop: LockedFlag? = nil) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = lines.flatMap { ["-e", $0] } + arguments
        return try runToEnd(task, stop: stop)
    }

    /// Runs it and says what it printed. Stopping a clean, which quitting does, ends the wait at once, so quitting never sits
    /// behind a password box nobody answers. The Finder's own box stays up: answered, it moves the thing to the Trash anyway,
    /// where it simply is, unrecorded.
    static func runToEnd(_ task: Process, stop: LockedFlag?) throws -> String {
        let output = Pipe()
        let errors = Pipe()
        task.standardOutput = output
        task.standardError = errors
        try task.run()
        var watch: DispatchSourceTimer?
        if let stop {
            let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
            timer.setEventHandler { if stop.value, task.isRunning { task.terminate() } }
            timer.resume()
            watch = timer
        }
        defer { watch?.cancel() }
        let said = output.fileHandleForReading.readDataToEndOfFile()
        let complaint = errors.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        if stop?.value == true, task.terminationReason == .uncaughtSignal { throw Cleaner.Failure.stopped }
        guard task.terminationStatus == 0 else { throw failure(from: String(decoding: complaint, as: UTF8.self)) }
        return String(decoding: said, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What the complaint means. It ends with the error's number.
    static func failure(from text: String) -> Failure {
        if text.contains("(-1743)") { return .notAllowed }
        if text.contains("(-128)") { return .cancelled }
        var reason = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for lead in ["execution error: ", "Finder got an error: "] {
            if let found = reason.range(of: lead) { reason = String(reason[found.upperBound...]) }
        }
        // The number at the end means nothing to anyone.
        if reason.hasSuffix(")"), let open = reason.lastIndex(of: "("), Int(reason[reason.index(after: open)...].dropLast()) != nil {
            reason = String(reason[..<open]).trimmingCharacters(in: .whitespaces)
        }
        return .failed(reason)
    }
}

/// Everything that touches files lives here, behind one check. During a scripted run it can only reach a throwaway
/// disk called HeadroomTest, whatever the script asks, so the app can't be used to reach your files that way.
enum Cleaner {
    static let testDisk = "/Volumes/HeadroomTest"
    /// The second test disk, the only other place a scripted check may copy to, for Backup.
    private static let testDrive = "/Volumes/HRDrive"
    nonisolated(unsafe) static var onlyInside: String? = ScriptRunner.path == nil ? nil : testDisk

    /// Whether a scripted check may act on this path: inside the test disk, or the second test disk Backup copies to.
    /// Everywhere, when it isn't a scripted check.
    static func mayAct(on path: String) -> Bool {
        guard let root = onlyInside else { return true }
        // As it's written, and where it really is: a link on the test disk can point anywhere.
        let place = realPathOfFolder((path as NSString).deletingLastPathComponent) + "/" + (path as NSString).lastPathComponent
        return [root, testDrive].contains { PathMath.isInside(path, $0) && (path == $0 || PathMath.isInside(place, realPath($0))) }
    }

    enum Failure: Error {
        case notAllowed
        case wouldOverwrite(String)
        case copyDidNotMatch(String)
        case sameFile
        case stopped
        /// It went to the Trash, and where it is there couldn't be found out, so Undo can't bring it back.
        case lostInTrash(String)
        /// The link that was to take a copy's place couldn't be made. The copy is back where it was, or, when even that
        /// failed, it's still in the Trash, at the place this carries.
        case linkFailed(leftInTrash: (place: String, identity: String?)?)
        /// Something in a folder being moved to another disk is neither a file, a folder nor a link, and can't be copied.
        case cantCopy(String)
        /// The copy a duplicate was to be kept as isn't there.
        case keptCopyGone
        /// A duplicate and the copy you keep were read side by side, and differ.
        case notSameAsKept
    }

    static func mayTouch(_ path: String, step: PlanStep = .trash) -> Bool {
        if !mayAct(on: path) { return false }
        if step == .uninstall { return Safety.canUninstall(path) }
        return Safety.canTrash(path)
    }

    /// Moves it to the Trash, and says where it ended up and which file it is. An app goes through the Finder, and so does
    /// anything else macOS won't let this app move itself.
    static func trash(_ path: String, step: PlanStep = .trash, stop: LockedFlag? = nil) throws -> (place: String, identity: String?) {
        guard mayTouch(path, step: step) else { throw Failure.notAllowed }
        // Going to the Trash is a rename, so the file is the same file there. Known beforehand, it can be found there even
        // when the move doesn't say where it went, and nothing is ever on record without it.
        guard let wanted = identity(of: path) else { throw CocoaError(.fileNoSuchFile) }
        func onRecord(_ said: String?) throws -> (place: String, identity: String?) {
            guard let landed = said.flatMap({ identity(of: $0) == wanted ? $0 : nil }) ?? findInTrash(wanted, from: path) else {
                throw Failure.lostInTrash(path)
            }
            return (visibleInTrash(landed), wanted)
        }
        if step == .uninstall, path.hasSuffix(".app") { return try onRecord(FinderAsk.moveToTrash(path, stop: stop)) }
        do {
            var result: NSURL?
            try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &result)
            return try onRecord(result?.path)
        } catch let error where isNoPermission(error) {
            return try onRecord(FinderAsk.moveToTrash(path, stop: stop))
        }
    }

    /// Where a file that has just gone to the Trash is now, when the move itself didn't say: the one thing in a Trash it
    /// could have gone to that is the same file.
    static func findInTrash(_ wanted: String, from original: String) -> String? {
        var folders = [NSHomeDirectory() + "/.Trash", PathMath.mount(of: original) + "/.Trashes/\(getuid())"]
        if let root = onlyInside { folders += [root + "/.Trash", root + "/.Trashes/\(getuid())", testDrive + "/.Trashes/\(getuid())"] }
        for folder in folders {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where identity(of: folder + "/" + name) == wanted {
                return folder + "/" + name
            }
        }
        return nil
    }

    /// The Finder hides a name that starts with a dot, in the Trash as anywhere else, so what you threw away would seem to have
    /// vanished. There it goes by its name without the dot. Undo knows where it is, and brings it back under its own name.
    static func visibleInTrash(_ place: String) -> String {
        let name = (place as NSString).lastPathComponent
        let bare = String(name.drop { $0 == "." })
        guard name.hasPrefix("."), !bare.isEmpty else { return place }
        let folder = (place as NSString).deletingLastPathComponent
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: place, isDirectory: &isFolder)
        // A file keeps its extension, as the Finder does it: "a 2.txt", not "a.txt 2".
        let ext = isFolder.boolValue ? "" : (bare as NSString).pathExtension
        let stem = ext.isEmpty ? bare : (bare as NSString).deletingPathExtension
        var target = folder + "/" + bare
        var copy = 2
        while FileManager.default.fileExists(atPath: target) {
            target = folder + "/" + stem + " \(copy)" + (ext.isEmpty ? "" : "." + ext)
            copy += 1
        }
        do {
            try FileManager.default.moveItem(atPath: place, toPath: target)
            return target
        } catch {
            return place
        }
    }

    /// Whether moving this takes more than you have. A file only needs its folder to be writable, however read-only the file
    /// itself is. A folder also has to be writable itself, because it gets a new parent.
    static func takesPassword(_ path: String) -> Bool {
        if access((path as NSString).deletingLastPathComponent, W_OK) != 0 { return true }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return false }
        return access(path, W_OK) != 0
    }

    private static func isNoPermission(_ error: Error) -> Bool {
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain, e.code == NSFileWriteNoPermissionError { return true }
        if e.domain == NSPOSIXErrorDomain, e.code == Int(EPERM) || e.code == Int(EACCES) { return true }
        if let under = e.userInfo[NSUnderlyingErrorKey] as? NSError { return isNoPermission(under) }
        return false
    }

    /// Why something didn't go, in words, for the list.
    static func whyItFailed(_ error: Error) -> CheckProblem {
        switch error {
        case FinderAsk.Failure.notAllowed:
            return .couldntGo(UIText.Inspector.FreeUp.Checks.notAllowedToControlFinder, askSettings: true)
        case FinderAsk.Failure.cancelled:
            return .couldntGo(UIText.Inspector.FreeUp.Checks.cancelled, askSettings: false)
        case FinderAsk.Failure.failed(let text):
            return .couldntGo(UIText.Inspector.FreeUp.Checks.finderCouldntMove(text), askSettings: false)
        case Failure.notAllowed:
            return .couldntGo(UIText.Inspector.FreeUp.Checks.protectedByMacOS, askSettings: false)
        case Failure.wouldOverwrite:
            return .couldntGo(UIText.Inspector.FreeUp.Checks.nameTaken, askSettings: false)
        case Failure.copyDidNotMatch:
            return .couldntGo(UIText.Inspector.FreeUp.Checks.copyDidntMatch, askSettings: false)
        case Failure.sameFile:
            return .couldntGo(UIText.Inspector.FreeUp.Checks.alreadyThere, askSettings: false)
        case Failure.stopped:
            return .couldntGo(UIText.Inspector.FreeUp.Checks.stoppedBeforeThisItem, askSettings: false)
        case Failure.lostInTrash:
            return .couldntGo(UIText.Inspector.FreeUp.Checks.notOnRecord, askSettings: false)
        case Failure.linkFailed(let left):
            return .couldntGo(
                left == nil ? UIText.Inspector.FreeUp.Checks.linkNotMade : UIText.Inspector.FreeUp.Checks.linkNotMadeCopyInTrash,
                askSettings: false)
        case Failure.cantCopy(let path):
            return .couldntGo(UIText.Inspector.FreeUp.Checks.cantCopyToOtherDisk((path as NSString).lastPathComponent), askSettings: false)
        case Failure.keptCopyGone:
            return .couldntGo(UIText.Inspector.FreeUp.Checks.keptCopyGone, askSettings: false)
        case Failure.notSameAsKept:
            return .couldntGo(UIText.Inspector.FreeUp.Checks.notSameAsKept, askSettings: false)
        default:
            return .couldntGo((error as NSError).localizedDescription, askSettings: false)
        }
    }

    /// Which file this is, whatever it's called now.
    static func identity(of path: String) -> String? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return "\(info.st_dev):\(info.st_ino)"
    }

    /// Whether this is still the file that was moved to the Trash, and not something that later took its name. With
    /// nothing on record to tell by, nothing says it is, and it's left for the Finder.
    static func isStillThat(_ thing: CleanedThing) -> Bool {
        guard let wanted = thing.identity else { return false }
        return identity(of: thing.inTrash) == wanted
    }

    /// Puts something back where it was. It never replaces what's there now, except the link that took a linked copy's place,
    /// and only while that is still a link to the copy that stayed.
    static func putBack(_ thing: CleanedThing) throws {
        if !mayAct(on: thing.original) { throw Failure.notAllowed }
        guard let kept = thing.linkedTo, isLink(thing.original, to: kept), isStillThat(thing) else { return try moveBack(thing) }
        let target = try? FileManager.default.destinationOfSymbolicLink(atPath: thing.original)
        unlink(thing.original)
        do {
            try moveBack(thing)
        } catch {
            // It stays in the Trash, so the link goes back in its place.
            if let target { symlink(target, thing.original) } else { link(kept, thing.original) }
            throw error
        }
    }

    private static func moveBack(_ thing: CleanedThing) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: thing.original) { throw Failure.wouldOverwrite(thing.original) }
        guard isStillThat(thing) else { throw Failure.notAllowed }
        let folder = (thing.original as NSString).deletingLastPathComponent
        let name = (thing.original as NSString).lastPathComponent
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        // What took the Finder to move out takes the Finder to bring back.
        if thing.original.hasSuffix(".app") {
            try FinderAsk.move(thing.inTrash, into: folder, named: name)
            return
        }
        do {
            try fm.moveItem(atPath: thing.inTrash, toPath: thing.original)
        } catch let error where isNoPermission(error) {
            try FinderAsk.move(thing.inTrash, into: folder, named: name)
        }
    }

    // MARK: Taking out copies

    /// What takes a copy's place once it's gone: nothing, a hard link to the copy kept, or a symlink to it.
    enum Replacement { case nothing, hardlink, symlink }

    /// Takes out a copy of the file at `kept`. Every byte of both is read and compared first, since a file that changed after
    /// it was compared isn't a copy any more. The copy goes to the Trash on record, as anything cleaned does, so Undo can put
    /// it back, and a hard link or a symlink to the kept file takes its place if asked; if that can't be made, the copy comes
    /// straight back. `trashing` is for the tests, which mustn't fill your Trash.
    static func replaceCopy(
        _ copy: String, of kept: String, with replacement: Replacement, stop: LockedFlag? = nil,
        trashing: (String) throws -> (place: String, identity: String?) = { try trash($0) }
    ) throws -> (place: String, identity: String?) {
        guard mayTouch(copy) else { throw Failure.notAllowed }
        if !mayAct(on: kept) { throw Failure.notAllowed }
        var a = stat(), b = stat()
        guard lstat(copy, &a) == 0, a.st_mode & S_IFMT == S_IFREG else { throw Failure.notAllowed }
        guard lstat(kept, &b) == 0 else { throw Failure.keptCopyGone }
        guard b.st_mode & S_IFMT == S_IFREG else { throw Failure.notSameAsKept }
        // A hard link can't cross disks.
        if replacement == .hardlink, a.st_dev != b.st_dev { throw Failure.notAllowed }
        guard a.st_dev != b.st_dev || a.st_ino != b.st_ino else { throw Failure.sameFile }
        guard a.st_size == b.st_size, try sameBytes(copy, kept, stop: stop) else { throw Failure.notSameAsKept }
        // Comparing a large pair can take minutes. Both paths must still name the files we compared.
        guard a.stillMatches(copy), b.stillMatches(kept) else { throw Failure.notSameAsKept }
        let moved = try trashing(copy)
        let made: Int32
        switch replacement {
        case .nothing: return moved
        case .hardlink: made = Darwin.link(kept, copy)
        case .symlink: made = Darwin.symlink(kept, copy)
        }
        guard made == 0 else {
            // Straight back. If even that fails, whoever asked is told where it is, so it stays on record.
            do {
                try FileManager.default.moveItem(atPath: moved.place, toPath: copy)
            } catch {
                throw Failure.linkFailed(leftInTrash: moved)
            }
            throw Failure.linkFailed(leftInTrash: nil)
        }
        return moved
    }

    /// Whether two paths are the same file: one file with two names.
    static func isSameFile(_ a: String, _ b: String) -> Bool {
        var x = stat(), y = stat()
        return lstat(a, &x) == 0 && lstat(b, &y) == 0 && x.st_dev == y.st_dev && x.st_ino == y.st_ino
    }

    /// Whether a path is the file at another under a second name, or a symlink to it: what took a copy's place. A link
    /// made by an earlier version points through the data volume, which is the same place.
    static func isLink(_ path: String, to kept: String) -> Bool {
        if isSameFile(path, kept) { return true }
        var s = stat()
        guard lstat(path, &s) == 0, s.st_mode & S_IFMT == S_IFLNK else { return false }
        return (try? FileManager.default.destinationOfSymbolicLink(atPath: path)).map(PathMath.visible) == PathMath.visible(kept)
    }

    /// Every byte of two files, read side by side past the file cache, so what you have open stays fast.
    static func sameBytes(_ a: String, _ b: String, stop: LockedFlag? = nil) throws -> Bool {
        let fa = open(a, O_RDONLY | O_NOFOLLOW | O_CLOEXEC), fb = open(b, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        defer {
            if fa >= 0 { close(fa) }
            if fb >= 0 { close(fb) }
        }
        guard fa >= 0, fb >= 0 else { return false }
        _ = fcntl(fa, F_NOCACHE, 1)
        _ = fcntl(fb, F_NOCACHE, 1)
        let size = 4 << 20
        let x = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16384)
        let y = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16384)
        defer {
            x.deallocate()
            y.deallocate()
        }
        func fill(_ fd: Int32, _ buffer: UnsafeMutableRawPointer) -> Int {
            var got = 0
            while got < size {
                let n = read(fd, buffer + got, size - got)
                if n < 0, errno == EINTR { continue }
                if n <= 0 { return n < 0 ? -1 : got }
                got += n
            }
            return got
        }
        while true {
            if stop?.value == true { throw Failure.stopped }
            let n = fill(fa, x), m = fill(fb, y)
            if n < 0 || n != m { return false }
            if n == 0 { return true }
            if memcmp(x, y, n) != 0 { return false }
        }
    }

    /// Only for something this app moved to the Trash. Anything else in there is left alone. Says whether it was deleted.
    @discardableResult
    static func deleteForGood(_ thing: CleanedThing) throws -> Bool {
        if !mayAct(on: thing.inTrash) { throw Failure.notAllowed }
        guard isInTrash(thing.inTrash) else { throw Failure.notAllowed }
        var there = stat()
        guard lstat(thing.inTrash, &there) == 0 else { return false }
        // Nothing on record says which file it was: it stays, and is counted as left in the Trash.
        guard thing.identity != nil else { throw Failure.notAllowed }
        // Something else has that name now. It isn't this app's to delete.
        guard isStillThat(thing) else { return false }
        try FileManager.default.removeItem(atPath: thing.inTrash)
        return true
    }

    /// Whether something is in a Trash: inside your own, or inside a disk's folder for one person. Never a Trash folder
    /// itself, and never a folder that's only called `.Trash` somewhere deeper: this is the last check before a file is
    /// deleted for good.
    static func isInTrash(_ path: String) -> Bool {
        guard let folder = trashFolder(holding: path) else { return false }
        return PathMath.visible(path).count > folder.count + 1
    }

    /// Whether this is a Trash folder itself.
    static func isTrashFolder(_ path: String) -> Bool {
        trashFolder(holding: path) == PathMath.visible(path)
    }

    /// The Trash folder a path is in, or is: `~/.Trash`, or `.Trashes/<person>` at the top of a disk. The folder the
    /// checks are held to has the same two at its top.
    private static func trashFolder(holding path: String) -> String? {
        let path = PathMath.visible(path)
        var own = [NSHomeDirectory()], shared = [""]
        if let root = onlyInside {
            own.append(root)
            shared.append(root)
        }
        let parts = path.split(separator: "/")
        if parts.count >= 2, parts[0] == "Volumes" { shared.append("/Volumes/" + parts[1]) }
        for top in own where PathMath.isInside(path, top + "/.Trash") { return top + "/.Trash" }
        for top in shared where path.hasPrefix(top + "/.Trashes/") {
            if let person = path.dropFirst(top.count + "/.Trashes/".count).split(separator: "/").first { return top + "/.Trashes/" + person }
        }
        return nil
    }

    /// Where your own things are, in the Trash folder that was planned. On other disks that's a folder per person.
    private static func yourTrash(in planned: String) -> String {
        planned.hasSuffix("/.Trashes") ? planned + "/\(getuid())" : planned
    }

    /// What's in this Trash right now.
    static func trashContents(_ planned: String) -> [String] {
        let folder = yourTrash(in: planned)
        guard isTrashFolder(folder), let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return [] }
        return names.filter { $0 != ".DS_Store" }.map { folder + "/" + $0 }
    }

    /// What was in the Trash when you said it could go. Anything thrown away since then stays. Returns how many couldn't be
    /// removed.
    static func deleteFromTrash(_ paths: [String], identities: [String: String] = [:]) -> Int {
        var failed = 0
        for path in paths {
            if !mayAct(on: path) { continue }
            guard isInTrash(path) else { continue }
            // Something else has that name now: it was thrown away later, so it stays.
            if let wanted = identities[path], identity(of: path) != wanted { continue }
            do { try FileManager.default.removeItem(atPath: path) } catch { failed += 1 }
        }
        return failed
    }

    /// What makes a disk this disk, whatever it's called.
    static func diskID(of path: String) -> String? {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
    }

    static func diskName(of path: String) -> String {
        (PathMath.mount(of: path) as NSString).lastPathComponent
    }

    private static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return (path as NSString).standardizingPath }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// The real path of a folder that may not exist yet: as much of it as does, plus the rest.
    private static func realPathOfFolder(_ folder: String) -> String {
        var existing = folder
        var rest: [String] = []
        while !FileManager.default.fileExists(atPath: existing), existing.count > 1 {
            rest.insert((existing as NSString).lastPathComponent, at: 0)
            existing = (existing as NSString).deletingLastPathComponent
        }
        return rest.reduce(realPath(existing)) { ($0 as NSString).appendingPathComponent($1) }
    }

    /// Whether moving this into that folder would land on itself or inside itself.
    static func moveIsOntoItself(_ path: String, into folder: String) -> Bool {
        let source = realPath(path)
        let target = realPathOfFolder(folder)
        return (source as NSString).deletingLastPathComponent == target || PathMath.isInside(target, source)
    }

    // MARK: Moving to another disk

    /// How far a move has got.
    struct MoveProgress: Sendable {
        var bytesDone: UInt64
        var bytesTotal: UInt64
        var file: String
    }

    /// Copies this into the folder, checks every byte against the original, and only then gives it its real name. If it
    /// stops halfway, nothing of the original has been touched and no half-copied file is left under a real name.
    static func copyAndVerify(_ path: String, into folder: String, stop: LockedFlag, progress: @escaping @Sendable (MoveProgress) -> Void) throws {
        if onlyInside != nil, !mayAct(on: path) || !mayAct(on: folder + "/copy") { throw Failure.notAllowed }
        // Onto itself would "succeed" and then send the only copy to the Trash.
        if moveIsOntoItself(path, into: folder) { throw Failure.sameFile }
        let fm = FileManager.default
        let name = (path as NSString).lastPathComponent
        let target = folder + "/" + name
        let total = Walker.size(of: path)
        var done: UInt64 = 0
        var lastFile: String?
        guard fm.fileExists(atPath: path) else { throw POSIXError(.ENOENT) }
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let keepsAttributes = DriveInfo.keepsAttributes(at: folder)

        func copyOne(_ from: String, _ to: String) throws {
            var info = stat()
            // Something that can't even be looked at can't be said to have been copied.
            guard lstat(from, &info) == 0 else { throw lastError() }
            let kind = info.st_mode & S_IFMT
            // What's already there under that name, itself and not what it may point at. It's never replaced, and it only
            // counts as the copy when it's exactly that.
            var there = stat()
            let taken = lstat(to, &there) == 0
            let kindThere = there.st_mode & S_IFMT
            if kind == S_IFLNK {
                let destination = try fm.destinationOfSymbolicLink(atPath: from)
                if taken {
                    guard kindThere == S_IFLNK, (try? fm.destinationOfSymbolicLink(atPath: to)) == destination else {
                        throw Failure.wouldOverwrite(to)
                    }
                    return
                }
                try fm.createSymbolicLink(atPath: to, withDestinationPath: destination)
                return
            }
            if kind == S_IFDIR {
                // A link to a folder would send the copy wherever it points.
                if taken, kindThere != S_IFDIR { throw Failure.wouldOverwrite(to) }
                try fm.createDirectory(atPath: to, withIntermediateDirectories: true)
                for child in try fm.contentsOfDirectory(atPath: from) {
                    if stop.value { throw Failure.stopped }
                    try copyOne(from + "/" + child, to + "/" + child)
                }
                // A file created or removed after enumeration makes the copy incomplete.
                guard info.stillMatches(from) else { throw Failure.copyDidNotMatch(from) }
                // Its dates and permissions, now that nothing more will change it, and where the disk can hold them its
                // tags, its icon and its access rules. A lock on it comes with them, last of all. One already there and
                // locked keeps what it has: it's the copy an earlier try finished, or a folder that isn't to be changed.
                if lockedBits(of: to) == 0 {
                    try copyAttributes(from, to, keepsAttributes ? COPYFILE_METADATA : COPYFILE_STAT, mustWork: keepsAttributes)
                    let locked = lockedBits(of: to)
                    if locked != 0 { lchflags(to, flags(of: to) & ~locked) }
                    info.putDates(on: to)
                    if locked != 0, lchflags(to, flags(of: to) | locked) != 0 { throw lastError() }
                }
                return
            }
            // A socket, a pipe or a device can't be copied, and leaving it out would send the only one to the Trash.
            guard kind == S_IFREG else { throw Failure.cantCopy(from) }
            // Exactly the same file is already there: nothing to copy. Anything else with that name is never replaced.
            if taken {
                guard kindThere == S_IFREG else { throw Failure.wouldOverwrite(to) }
                // The very same file, reached another way, is not a copy of it.
                if identity(of: to) == identity(of: from) { throw Failure.sameFile }
                if try hash(to) == hash(from) {
                    done &+= UInt64(info.st_size)
                    progress(MoveProgress(bytesDone: done, bytesTotal: total, file: (from as NSString).lastPathComponent))
                    guard info.stillMatches(from), there.stillMatches(to) else { throw Failure.copyDidNotMatch(from) }
                    // A copy that stopped halfway may have left this without making sure of it.
                    lastFile = to
                    return
                }
                throw Failure.wouldOverwrite(to)
            }
            // A sibling with the old predictable suffix could itself be a user file or even a folder.
            let temporary = PartFile.path(in: (to as NSString).deletingLastPathComponent)
            var owned: FileVersion?
            var hold: PartFile.Hold?
            defer { withExtendedLifetime(hold) {} }
            var named = false
            do {
                let before = done
                let sourceHash = try copyHashing(from, temporary, owned: &owned, hold: &hold) { copied in
                    done = before &+ copied
                    progress(MoveProgress(bytesDone: done, bytesTotal: total, file: (from as NSString).lastPathComponent))
                    if stop.value { throw Failure.stopped }
                }
                // Read back what actually reached the disk, not what's in memory.
                forgetCachedCopy(temporary)
                guard try hash(temporary, uncached: true) == sourceHash else { throw Failure.copyDidNotMatch(from) }
                guard info.stillMatches(from) else { throw Failure.copyDidNotMatch(from) }
                // Dates and permissions always. Extended attributes only where the disk can hold them, or they
                // become a litter of ._ files.
                try copyAttributes(from, temporary, keepsAttributes ? COPYFILE_STAT | COPYFILE_XATTR : COPYFILE_STAT, mustWork: keepsAttributes)
                // A lock came over with the permissions, and a locked file can't be given its name. Neither can one with a
                // rule against deleting it. So the lock comes off for the rename, and both go on once it has its name.
                let locked = lockedBits(of: temporary)
                if locked != 0, lchflags(temporary, flags(of: temporary) & ~locked) != 0 { throw lastError() }
                // `copyfile` leaves out when it was created.
                info.putDates(on: temporary)
                guard let owned, let current = FileVersion(regularFile: temporary), owned.isSameFile(as: current),
                    info.stillMatches(from)
                else { throw Failure.copyDidNotMatch(from) }
                try fm.moveItem(atPath: temporary, toPath: to)
                named = true
                if keepsAttributes { try copyAttributes(from, to, COPYFILE_ACL, mustWork: true) }
                if locked != 0, lchflags(to, flags(of: to) | locked) != 0 { throw lastError() }
                lastFile = to
            } catch {
                // A copy that isn't all the original was doesn't keep the name: the next try would take it for finished.
                if let owned { removeOwnCopy(named ? to : temporary, matching: owned) }
                throw error
            }
        }
        try copyOne(path, target)
        if let lastFile { try flushToDisk(lastFile) }
        if stop.value { throw Failure.stopped }
    }

    /// What keeps a file or folder from being renamed, removed or changed: locked in the Finder, or only to be added to.
    private static let locks = UInt32(UF_IMMUTABLE | UF_APPEND)

    private static func flags(of path: String) -> UInt32 {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_flags : 0
    }

    private static func lockedBits(of path: String) -> UInt32 { flags(of: path) & locks }

    /// Copies dates and permissions, extended attributes or access rules, as `what` says, from one to the other. Where the
    /// disk holds them all, failing is an error: the copy would be without something the original has.
    private static func copyAttributes(_ from: String, _ to: String, _ what: Int32, mustWork: Bool) throws {
        if copyfile(from, to, nil, copyfile_flags_t(what)) != 0, mustWork { throw lastError() }
    }

    /// Undo only this attempt's own regular file, including a lock or rule copied onto it.
    private static func removeOwnCopy(_ path: String, matching owned: FileVersion) {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, owned.isSameFile(as: FileVersion(info)) else { return }
        if info.st_flags & locks != 0 { lchflags(path, info.st_flags & ~locks) }
        if let rules = acl_get_link_np(path, ACL_TYPE_EXTENDED) {
            acl_free(UnsafeMutableRawPointer(rules))
            if let none = acl_init(0) {
                acl_set_link_np(path, ACL_TYPE_EXTENDED, none)
                acl_free(UnsafeMutableRawPointer(none))
            }
        }
        unlink(path)
    }

    private static func lastError() -> POSIXError { FileBytes.lastError() }

    private static func copyHashing(
        _ from: String, _ to: String, owned: inout FileVersion?, hold: inout PartFile.Hold?, each: (UInt64) throws -> Void
    ) throws -> SHA256Digest {
        let source = open(from, O_RDONLY | O_NOFOLLOW)
        guard source >= 0 else { throw lastError() }
        defer { close(source) }
        let target = open(to, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard target >= 0 else { throw lastError() }
        hold = PartFile.Hold(to)
        // On exFAT an empty file has a temporary inode. Its stable identity arrives with its first allocated
        // cluster. Read it from our open descriptor on the way out, including on a stopped or failed copy.
        defer {
            var created = stat()
            if fstat(target, &created) == 0 { owned = FileVersion(created) }
            close(target)
        }
        let digest = try FileBytes.pass(source, into: target, each: each).digest
        // On its way to the disk, so that it can be read back. `flushToDisk` makes sure of all of it once at the end.
        if fsync(target) != 0 { throw lastError() }
        return digest
    }

    /// Everything written so far is on the disk for good when this returns. It makes the disk empty its own cache, which takes
    /// about 10 ms and covers every file, so once for a whole copy is enough. For each of many small files it would be nine
    /// tenths of the work. Nothing goes to the Trash until this has happened.
    private static func flushToDisk(_ path: String) throws {
        let file = open(path, O_RDONLY)
        guard file >= 0 else { throw lastError() }
        defer { close(file) }
        // Not every disk can do the full version of this, but something has to reach the disk.
        if fcntl(file, F_FULLFSYNC) != 0, fsync(file) != 0 { throw lastError() }
    }

    /// Asks macOS to drop what it remembers of this file, so the next read comes from the disk itself.
    private static func forgetCachedCopy(_ path: String) {
        let file = open(path, O_RDONLY)
        guard file >= 0 else { return }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_size > 0 else { return }
        let size = Int(info.st_size)
        guard let map = mmap(nil, size, PROT_READ, MAP_SHARED, file, 0), map != UnsafeMutableRawPointer(bitPattern: -1) else { return }
        msync(map, size, MS_INVALIDATE)
        munmap(map, size)
    }

    private static func hash(_ path: String, uncached: Bool = false) throws -> SHA256Digest {
        let file = open(path, O_RDONLY | O_NOFOLLOW)
        guard file >= 0 else { throw lastError() }
        defer { close(file) }
        if uncached { _ = fcntl(file, F_NOCACHE, 1) }
        return try FileBytes.pass(file) { _ in }.digest
    }
}
