import CryptoKit
import Darwin
import Foundation

/// Copies big files between the Mac and a drive, and proves every copy: the file is hashed as it's read, the copy is read
/// back from the drive itself, past every cache, and hashed again, and only a copy whose hash matches gets its real name.
/// Nothing here removes the original; that's the Trash's job, afterwards, and only for a copy that's proved.
enum DriveMover {
    /// How much is read or written at a time.
    static let chunk = 8 << 20

    enum Failure: Error, Equatable {
        case notThere
        case notAFile
        case differentFileThere(String)
        case alreadyThere(String)
        case driveMissing(String)
        case noRoom(needed: UInt64, free: UInt64, onMac: Bool)
        case mismatch
        case changedWhileCopying
        case stopped
        case notAllowed
        case io(String)

        var text: String {
            switch self {
            case .notThere: UIText.Inspector.Backup.notFound
            case .notAFile: UIText.Inspector.Backup.onlyFilesCanBeMoved
            case .differentFileThere(let path): UIText.Inspector.Backup.differentFileAt(DiskTree.friendly(path))
            case .alreadyThere(let path): UIText.Inspector.Backup.somethingAt(DiskTree.friendly(path))
            case .driveMissing(let name): UIText.Inspector.Backup.driveNotConnected(name)
            case .noRoom(let needed, let free, let onMac):
                onMac
                    ? UIText.Inspector.Backup.needsRoomOnMac(formatBytes(needed), free: formatBytes(free))
                    : UIText.Inspector.Backup.needsRoom(formatBytes(needed), free: formatBytes(free))
            case .mismatch: UIText.Inspector.Backup.theCopyDidntMatch
            case .changedWhileCopying: UIText.Inspector.Backup.changedWhileCopying
            case .stopped: UIText.Inspector.Backup.stoppedWhileMoving
            case .notAllowed: UIText.Inspector.Backup.protected
            case .io(let why): why
            }
        }
    }

    /// How far one file has got.
    struct Progress: Sendable {
        enum Phase: Sendable { case copying, checking }
        var phase: Phase
        var bytes: UInt64
        var of: UInt64
    }

    /// What became of a copy.
    struct Copied: Sendable, Equatable {
        var target: String
        var hash: String
        var size: UInt64
        /// It was on the drive already, the same to the last byte, so nothing was copied.
        var wasThere: Bool
        let sourceVersion: FileVersion
        let targetVersion: FileVersion

        /// Saving the move record can take time. Both copies must still exist when the original is about to go.
        func isCurrent(source: String) -> Bool { sourceVersion.stillMatches(source) && targetVersion.stillMatches(target) }
    }

    /// Where a scripted check may write. Real moves are never made by a script, except between Headroom's two test disks.
    private static func mayWrite(_ path: String) -> Bool { Cleaner.mayAct(on: path) }

    static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }

    /// Whether the drive a path is on is still connected. One that's unplugged leaves nothing mounted where it was.
    static func driveIsThere(for path: String) -> Bool {
        let mount = PathMath.mount(of: path)
        var disk = statfs()
        return statfs(mount, &disk) == 0 && disk.mountedOn == mount
    }

    /// Why a file didn't make it. When the drive isn't connected any more, that's the reason, whatever the read or the
    /// write that failed said. `path` is the file's place on the drive.
    static func failure(_ error: Error, drive name: String, at path: String) -> Failure {
        let failure = (error as? Failure) ?? .io(error.localizedDescription)
        return failure == .stopped || driveIsThere(for: path) ? failure : .driveMissing(name)
    }

    /// What macOS keeps about a file beside its bytes that the Finder shows, or that guards it: its tags, where it came
    /// from, and its quarantine. Not every drive holds them, and nothing extra is written on a drive, so a moved file's are
    /// kept on record and go back on the file when it comes back.
    static let keptAttributes = ["com.apple.metadata:_kMDItemUserTags", "com.apple.metadata:kMDItemWhereFroms", "com.apple.quarantine"]
    /// Each is small. Anything bigger under one of those names isn't what it says.
    private static let largestAttribute = 64 << 10

    /// The ones a file has now.
    static func attributes(of path: String) -> [String: Data] {
        var out: [String: Data] = [:]
        for name in keptAttributes {
            let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
            guard size > 0, size <= largestAttribute else { continue }
            var value = Data(count: size)
            let got = value.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
            if got == size { out[name] = value }
        }
        return out
    }

    /// Puts them on a file. Only those names: a record is a file anyone can write.
    private static func set(_ attributes: [String: Data], on path: String) {
        for name in keptAttributes {
            guard let value = attributes[name], !value.isEmpty, value.count <= largestAttribute else { continue }
            _ = value.withUnsafeBytes { setxattr(path, name, $0.baseAddress, value.count, 0, XATTR_NOFOLLOW) }
        }
    }

    /// Gives a finished file its name, never over something already there. Where the file system can't promise that in one
    /// step, as exFAT can't, it looks first: nothing else writes into the folder a run is copying to.
    static func name(_ part: String, as target: String) throws {
        if renamex_np(part, target, UInt32(RENAME_EXCL)) == 0 { return }
        let why = errno
        guard why == ENOTSUP || why == EINVAL else {
            throw why == EEXIST ? Failure.alreadyThere(target) : Failure.io(String(cString: strerror(why)))
        }
        var there = stat()
        if lstat(target, &there) == 0 { throw Failure.alreadyThere(target) }
        guard Darwin.rename(part, target) == 0 else { throw Failure.io(String(cString: strerror(errno))) }
    }

    /// macOS gives everything an app makes a `com.apple.provenance` attribute, which the app can't take off, and on a drive
    /// that can't hold attributes, as exFAT can't, it keeps them in a `._name` file beside it: a whole cluster, 128 KB on a
    /// large drive. For what Backup has just made, a copy or a folder for it, that file goes. Nothing else's is touched.
    private static func appleDouble(for path: String) -> String? {
        let double = (path as NSString).deletingLastPathComponent + "/._" + (path as NSString).lastPathComponent
        var info = stat()
        guard lstat(double, &info) != 0, errno == ENOENT, mayWrite(double) else { return nil }
        return double
    }

    private static func dropAppleDouble(_ path: String) {
        guard let version = FileVersion(regularFile: path), version.size >= 26, version.size <= 64 << 10 else { return }
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var signature: UInt32 = 0
        guard read(fd, &signature, 4) == 4, signature.bigEndian == 0x0005_1607, version.stillMatches(path) else { return }
        unlink(path)
    }

    /// Reads a whole file past the cache, hashing it, and says its hash and size.
    static func hash(_ path: String, stop: LockedFlag? = nil, progress: ((UInt64) -> Void)? = nil) throws -> (hash: String, size: UInt64) {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw errno == ENOENT ? Failure.notThere : Failure.io(String(cString: strerror(errno))) }
        defer { close(fd) }
        var start = stat()
        guard fstat(fd, &start) == 0, start.st_mode & S_IFMT == S_IFREG else { throw Failure.notAFile }
        _ = fcntl(fd, F_NOCACHE, 1)
        var hasher = SHA256()
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16384)
        defer { buffer.deallocate() }
        var total: UInt64 = 0
        while true {
            if stop?.value == true { throw Failure.stopped }
            let got = read(fd, buffer, chunk)
            if got < 0 {
                if errno == EINTR { continue }
                throw Failure.io(String(cString: strerror(errno)))
            }
            if got == 0 { break }
            hasher.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: got))
            total &+= UInt64(got)
            progress?(total)
        }
        guard stop?.value != true else { throw Failure.stopped }
        guard total == start.st_size, start.stillMatches(path) else { throw Failure.changedWhileCopying }
        return (hex(hasher.finalize()), total)
    }

    /// Copies one file to `target`, hashing it on the way, then reads the copy back from the drive and hashes it again.
    /// Only a copy that matches is given its name, and it never replaces anything: something already there is either the
    /// same file, which is left as it is, or a reason to stop. `expected` is the hash the original must have, when it's known.
    /// The copy gets the original's dates, and its permissions where both disks keep them. `mode` and `attributes` are the
    /// ones on record for a file that's coming back, which its drive may not have held. `toMac` says which way it's going,
    /// for what a disk without room is called: Backup's two sides are the drive and this Mac, whatever disk is shown.
    static func copy(
        _ source: String, to target: String, expected: String? = nil, mode: UInt16? = nil, attributes: [String: Data] = [:], toMac: Bool = false,
        stop: LockedFlag, progress: @escaping (Progress) -> Void
    ) throws -> Copied {
        guard mayWrite(target), mayWrite(source) else { throw Failure.notAllowed }
        var info = stat()
        guard lstat(source, &info) == 0 else { throw Failure.notThere }
        guard info.st_mode & S_IFMT == S_IFREG else { throw Failure.notAFile }
        let size = UInt64(info.st_size)
        let fm = FileManager.default
        var there = stat()
        if lstat(target, &there) == 0 {
            // Already copied, perhaps by an earlier run that stopped before the end: it's that file only if every byte says so.
            guard there.st_mode & S_IFMT == S_IFREG, UInt64(there.st_size) == size else { throw Failure.differentFileThere(target) }
            guard !FileVersion(info).isSameFile(as: FileVersion(there)) else { throw Failure.differentFileThere(target) }
            let mine = try hash(source, stop: stop) { progress(Progress(phase: .copying, bytes: $0, of: size)) }
            let theirs = try hash(target, stop: stop) { progress(Progress(phase: .checking, bytes: $0, of: size)) }
            guard mine.hash == theirs.hash, expected.map({ $0 == mine.hash }) ?? true else { throw Failure.differentFileThere(target) }
            guard info.stillMatches(source), there.stillMatches(target) else { throw Failure.changedWhileCopying }
            return Copied(
                target: target, hash: mine.hash, size: size, wasThere: true, sourceVersion: FileVersion(info), targetVersion: FileVersion(there))
        }
        let folder = (target as NSString).deletingLastPathComponent
        // The folders made for it, from the first that wasn't there, so each one's `._` file can go too.
        var made: [String] = []
        var up = folder
        while !fm.fileExists(atPath: up), up.count > 1 {
            made.insert(up, at: 0)
            up = (up as NSString).deletingLastPathComponent
        }
        // Room for it, before anything is written.
        if let free = DriveInfo.free(at: up), size > free { throw Failure.noRoom(needed: size, free: free, onMac: toMac) }
        let keeps = DriveInfo.keepsAttributes(at: up)
        let folderDoubles = keeps ? [] : made.compactMap { appleDouble(for: $0) }
        let targetDouble = keeps ? nil : appleDouble(for: target)
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for path in folderDoubles { dropAppleDouble(path) }
        // Hidden while it's being written, and removed if anything goes wrong: a half copy never has the real name.
        let part = folder + "/." + UUID().uuidString + ".hrpart"

        let input = open(source, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard input >= 0 else { throw Failure.io(String(cString: strerror(errno))) }
        defer { close(input) }
        _ = fcntl(input, F_NOCACHE, 1)
        let output = open(part, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard output >= 0 else { throw Failure.io(String(cString: strerror(errno))) }
        var keep = false
        defer { if !keep { unlink(part) } }
        var closedOutput = false
        defer { if !closedOutput { close(output) } }
        _ = fcntl(output, F_NOCACHE, 1)
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16384)
        defer { buffer.deallocate() }
        var hasher = SHA256()
        var done: UInt64 = 0
        while true {
            if stop.value { throw Failure.stopped }
            let got = read(input, buffer, chunk)
            if got < 0 {
                if errno == EINTR { continue }
                throw Failure.io(String(cString: strerror(errno)))
            }
            if got == 0 { break }
            hasher.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: got))
            var written = 0
            while written < got {
                let wrote = write(output, buffer + written, got - written)
                if wrote < 0 {
                    if errno == EINTR { continue }
                    // A disk that filled up, or a drive that went away.
                    throw Failure.io(errno == ENOSPC ? fullText(toMac: toMac) : String(cString: strerror(errno)))
                }
                guard wrote > 0 else { throw Failure.io(String(cString: strerror(EIO))) }
                written += wrote
            }
            done &+= UInt64(got)
            progress(Progress(phase: .copying, bytes: done, of: size))
        }
        // On the drive itself, not in a cache that would be lost if it's unplugged now.
        if fcntl(output, F_FULLFSYNC) != 0, fsync(output) != 0 { throw Failure.io(String(cString: strerror(errno))) }
        closedOutput = true
        guard close(output) == 0 else { throw Failure.io(String(cString: strerror(errno))) }
        let sourceHash = hex(hasher.finalize())
        if let expected, expected != sourceHash { throw Failure.mismatch }
        // The original mustn't have changed while it was read.
        guard done == size, info.stillMatches(source) else { throw Failure.changedWhileCopying }
        let copyHash = try hash(part, stop: stop) { progress(Progress(phase: .checking, bytes: $0, of: size)) }
        guard copyHash.hash == sourceHash, copyHash.size == size else { throw Failure.mismatch }
        // The source could also change during the second pass, while the drive was being read back.
        guard info.stillMatches(source) else { throw Failure.changedWhileCopying }
        // What it has besides its bytes, where this disk keeps such things: the attributes on record, and the permissions on
        // record or else the original's own, when its disk keeps them. Its dates, as the original had them, everywhere.
        if keeps { set(attributes, on: part) }
        var times = [info.st_atimespec, info.st_mtimespec]
        _ = utimensat(AT_FDCWD, part, &times, 0)
        if keeps, let permissions = mode ?? (DriveInfo.keepsAttributes(at: source) ? UInt16(info.st_mode & 0o777) : nil) {
            _ = chmod(part, mode_t(permissions))
        }
        guard !stop.value else { throw Failure.stopped }
        guard let partVersion = FileVersion(regularFile: part) else { throw Failure.mismatch }
        try name(part, as: target)
        keep = true
        if let targetDouble { dropAppleDouble(targetDouble) }
        try FileSync.afterRename(target)
        guard let version = FileVersion(regularFile: target), partVersion.isSameFile(as: version), version.size == size,
            info.stillMatches(source)
        else { throw Failure.changedWhileCopying }
        return Copied(
            target: target, hash: sourceHash, size: size, wasThere: false, sourceVersion: FileVersion(info), targetVersion: version)
    }

    /// What a full disk is called: this Mac, or the drive.
    static func fullText(toMac: Bool) -> String {
        toMac ? UIText.Inspector.Backup.thisMacIsFull : UIText.Inspector.Backup.theDriveIsFull
    }

    /// Writes a moved file's note where the file was: whole, or not at all, and never over something else.
    static func writeNote(_ note: MovedNote) throws { try writeNew(note.text, to: note.notePath) }

    /// Writes a small file whole, or not at all, and never over something else.
    private static func writeNew(_ text: String, to path: String) throws {
        guard mayWrite(path) else { throw Failure.notAllowed }
        var info = stat()
        if lstat(path, &info) == 0 {
            // A link to another file is never an existing note.
            if info.st_mode & S_IFMT == S_IFREG, info.st_size == text.utf8.count, FileManager.default.contents(atPath: path) == Data(text.utf8) {
                return
            }
            throw Failure.alreadyThere(path)
        }
        let folder = (path as NSString).deletingLastPathComponent
        let part = folder + "/." + UUID().uuidString + ".hrpart"
        do { try Data(text.utf8).write(to: URL(fileURLWithPath: part), options: .withoutOverwriting) } catch {
            throw Failure.io(UIText.Inspector.Backup.couldntWrite(DiskTree.friendly(path)))
        }
        defer { unlink(part) }
        try FileSync.flush(part)
        try name(part, as: path)
        try FileSync.afterRename(path)
    }

    /// Sends one file to the drive: the copy, and for a move its record, which is also written where the file was as a
    /// note unless notes are off. Nothing is removed here: the original is still where it was when this returns, and only
    /// then may it go to the Trash.
    static func send(
        _ source: String, to target: String, drive: DriveInfo, move: Bool, leavingNote: Bool = true, stop: LockedFlag,
        progress: @escaping (Progress) -> Void
    ) throws -> (copied: Copied, note: MovedNote?) {
        guard let relative = BackupPaths.folder(target, onDriveAt: drive.mountPath), RelativePath.isValid(relative) else {
            throw Failure.notAllowed
        }
        // Only a move needs metadata on record. A plain copy already preserves what the drive can hold.
        if !move { return (try copy(source, to: target, stop: stop, progress: progress), nil) }
        var info = stat()
        let mode = lstat(source, &info) == 0 ? UInt16(info.st_mode & 0o777) : nil
        let attributes = attributes(of: source)
        let copied = try copy(source, to: target, stop: stop, progress: progress)
        // Nothing else goes on the drive: the hash is kept on the Mac.
        guard info.stillMatches(source) else { throw Failure.changedWhileCopying }
        let note = MovedNote(
            name: (source as NSString).lastPathComponent, size: copied.size, sha256: copied.hash, driveName: drive.name,
            driveID: drive.uuid, drivePath: relative,
            moved: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)),
            notePath: MovedNote.notePath(for: source), mode: mode, attributes: attributes.isEmpty ? nil : attributes)
        if leavingNote { try writeNote(note) }
        return (copied, note)
    }

    /// Brings a moved file back to where it was, from the drive, and proves it against the hash on record. It gets the
    /// permissions, tags, Where from and quarantine it had, from its record. The record and the note are left for the caller
    /// to remove, and the drive keeps its copy.
    static func bringBack(_ note: MovedNote, from drive: DriveInfo, stop: LockedFlag, progress: @escaping (Progress) -> Void) throws -> Copied {
        let source = note.pathOnDrive(mountedAt: drive.mountPath)
        guard FileManager.default.fileExists(atPath: source) else { throw Failure.notThere }
        return try copy(
            source, to: note.originalPath, expected: note.sha256, mode: note.mode, attributes: note.attributes ?? [:], toMac: true, stop: stop,
            progress: progress)
    }

    /// What reading a moved file on the drive again found.
    enum Check: Equatable, Sendable {
        case fine
        case missing
        case changed
        case driveMissing
        case stopped

        var text: String {
            switch self {
            case .fine: UIText.Inspector.Backup.verified
            case .missing: UIText.Inspector.Backup.missingFromTheDrive
            case .changed: UIText.Inspector.Backup.changedOnTheDrive
            case .driveMissing: UIText.Inspector.Backup.driveUnplugged
            case .stopped: UIText.Inspector.Backup.stopped
            }
        }
    }

    /// Reads a moved file on the drive and compares it with its record, and with the hash beside it.
    static func verify(_ note: MovedNote, on drive: DriveInfo?, stop: LockedFlag, progress: ((UInt64) -> Void)? = nil) -> Check {
        guard let drive else { return .driveMissing }
        let path = note.pathOnDrive(mountedAt: drive.mountPath)
        var info = stat()
        // A drive unplugged while it's read is that, not a file that's missing or changed.
        guard lstat(path, &info) == 0 else { return driveIsThere(for: path) ? .missing : .driveMissing }
        guard UInt64(info.st_size) == note.size else { return .changed }
        guard let found = try? hash(path, stop: stop, progress: progress) else {
            return stop.value ? .stopped : driveIsThere(for: path) ? .changed : .driveMissing
        }
        if let beside = Sidecar.hash(for: path), beside != note.sha256 { return .changed }
        return found.hash == note.sha256 ? .fine : .changed
    }
}
