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
