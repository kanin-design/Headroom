import CryptoKit
import Darwin
import Foundation

/// Whole files, hashed as they're read: what Free Up's Move and Backup's copies share.
enum FileBytes {
    /// How much is read or written at a time.
    static let chunk = 8 << 20

    /// Why the call just before this failed, as the system gave it.
    static func lastError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    /// Reads an open file to its end, hashing it, and writes it to another when there is one. `each` hears how much has
    /// gone after every chunk, and ends it by throwing.
    static func pass(_ input: Int32, into output: Int32? = nil, each: (UInt64) throws -> Void) throws -> (digest: SHA256Digest, size: UInt64) {
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16384)
        defer { buffer.deallocate() }
        var hasher = SHA256()
        var done: UInt64 = 0
        while true {
            let got = read(input, buffer, chunk)
            // A signal arriving mid-call isn't a failure: the call is made again.
            if got < 0, errno == EINTR { continue }
            if got < 0 { throw lastError() }
            if got == 0 { return (hasher.finalize(), done) }
            hasher.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: got))
            var written = 0
            while let output, written < got {
                let wrote = write(output, buffer + written, got - written)
                if wrote < 0, errno == EINTR { continue }
                if wrote < 0 { throw lastError() }
                if wrote == 0 { throw POSIXError(.EIO) }
                written += wrote
            }
            done &+= UInt64(got)
            try each(done)
        }
    }
}

/// The hidden file a copy is written to until it's proved and gets its name: `.<UUID>.hrpart`, beside the place it's for. A
/// copy that fails takes its own away. One that's cut off, by a drive that's unplugged or a crash, can't, and leaves it.
enum PartFile {
    static let ext = ".hrpart"

    static func path(in folder: String) -> String { folder + "/." + UUID().uuidString + ext }

    static func isOne(_ name: String) -> Bool {
        name.hasPrefix(".") && name.hasSuffix(ext) && UUID(uuidString: String(name.dropFirst().dropLast(ext.count))) != nil
    }

    /// Says that a part is being written, for as long as this is kept: `removeCutOff` leaves it alone.
    final class Hold {
        private let fd: Int32

        init(_ path: String) {
            fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            if fd >= 0 { flock(fd, LOCK_SH | LOCK_NB) }
        }

        deinit { if fd >= 0 { close(fd) } }
    }

    /// Takes away parts nothing is writing: the leftovers of copies that were cut off. A part made in the last ten minutes
    /// stays, in case another copy of Headroom is about to hold it.
    static func removeCutOff(_ paths: [String]) {
        for path in paths where isOne((path as NSString).lastPathComponent) && Cleaner.mayAct(on: path) {
            let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, flock(fd, LOCK_EX | LOCK_NB) == 0,
                time(nil) - max(info.st_mtimespec.tv_sec, info.st_birthtimespec.tv_sec) > 600, info.stillMatches(path)
            else { continue }
            unlink(path)
        }
    }
}
