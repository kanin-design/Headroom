import Darwin
import Foundation

/// A copy is proof about a particular version of a file, not everything that will ever have the same name.
struct FileVersion: Sendable, Equatable {
    let device: dev_t
    let inode: ino_t
    let size: off_t
    private let modifiedSeconds: Int
    private let modifiedNanos: Int
    private let changedSeconds: Int
    private let changedNanos: Int

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanos = info.st_mtimespec.tv_nsec
        changedSeconds = info.st_ctimespec.tv_sec
        changedNanos = info.st_ctimespec.tv_nsec
    }

    init?(regularFile path: String) {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        self.init(info)
    }

    func isSameFile(as other: FileVersion) -> Bool { device == other.device && inode == other.inode }

    func stillMatches(_ path: String) -> Bool {
        var now = stat()
        return lstat(path, &now) == 0 && FileVersion(now) == self
    }
}

extension stat {
    func stillMatches(_ path: String) -> Bool { FileVersion(self).stillMatches(path) }

    /// Gives a file the dates this one has: created, changed and last opened, set together because an earlier change date
    /// set by itself pulls the creation date back with it.
    func putDates(on path: String) {
        var wanted = attrlist()
        wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        wanted.commonattr = attrgroup_t(ATTR_CMN_CRTIME | ATTR_CMN_MODTIME | ATTR_CMN_ACCTIME)
        var dates = [st_birthtimespec, st_mtimespec, st_atimespec]
        let size = MemoryLayout<timespec>.stride * dates.count
        // A disk that doesn't know when a file was created says 1970.
        if st_birthtimespec.tv_sec > 0, setattrlist(path, &wanted, &dates, size, UInt32(FSOPT_NOFOLLOW)) == 0 { return }
        var times = [st_atimespec, st_mtimespec]
        _ = utimensat(AT_FDCWD, path, &times, AT_SYMLINK_NOFOLLOW)
    }
}

/// Write a completed file, then its new directory entry, through to storage. Some removable file systems
/// support syncing a file but not a directory. A real I/O failure must still stop a move.
enum FileSync {
    static func flush(_ path: String, directory: Bool = false) throws {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | (directory ? O_DIRECTORY : 0))
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        if fcntl(fd, F_FULLFSYNC) != 0, fsync(fd) != 0 {
            if directory && (errno == EINVAL || errno == ENOTSUP) { return }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    static func afterRename(_ path: String) throws {
        try flush((path as NSString).deletingLastPathComponent, directory: true)
    }
}
