import Foundation
import OSLog

private let attrFileDataLength: UInt32 = 0x0000_0200

/// What Backup last read on a drive, so the drive's half can be drawn while it's unplugged. One per drive, by the drive's
/// own ID, with every file's size and date and when each folder was read.
struct DriveListing: Codable, Equatable {
    struct File: Codable, Equatable {
        /// What the file says it holds, which is what's compared, and the space it takes, which is what's drawn.
        var size: UInt64
        var allocated: UInt64
        var modified: UInt32
    }

    /// By path from the drive's top.
    var files: [String: File] = [:]
    /// The folders that were read, from the drive's top, and when.
    var folders: [String: Date] = [:]

    /// When this folder, or one it's in, was last read. Nil when it never was.
    func readAt(_ folder: String) -> Date? {
        var path = folder
        while true {
            if let date = folders[path] { return date }
            if path.isEmpty { return nil }
            path = RelativePath.parent(of: path)
        }
    }

    /// The files under a folder, by their path from it.
    func files(under folder: String) -> [String: File] {
        if folder.isEmpty { return files }
        let depth = RelativePath.components(in: folder)
        let prefix = (folder + "/").precomposedStringWithCanonicalMapping
        var out: [String: File] = [:]
        for (path, file) in files where path.precomposedStringWithCanonicalMapping.utf8.starts(with: prefix.utf8) {
            if let relative = RelativePath.dropping(depth, from: path) { out[relative] = file }
        }
        return out
    }
}

enum DriveListings {
    /// Where they're kept. Tests keep theirs somewhere of their own.
    nonisolated(unsafe) static var folder = AppData.folder.appendingPathComponent("drives", isDirectory: true)

    static func snapshot(_ drive: String, under folder: String) -> DriveListingStore.Snapshot? {
        DriveListingStore(drive: drive, directory: self.folder).snapshot(under: folder)
    }

    /// What reading a folder on a drive found.
    struct Read {
        var files: [String: DriveListing.File]
        /// Everything in it could be read. When something couldn't, as when the drive is unplugged halfway, this is less
        /// than what's there, and it mustn't take the place of what was known.
        var isWhole: Bool
        /// What copies that were cut off left there (`PartFile`), by their paths.
        var cutOff: [String] = []
    }

    /// Read and remember only a complete observation of the selected drive. Its mount may be reused while the
    /// walk is in progress. A folder not yet created on this drive is a valid empty observation. What copies that were cut
    /// off left there is taken away.
    static func readAndRecord(_ folder: String, on drive: DriveInfo, stop: LockedFlag? = nil) -> Read? {
        guard let relative = BackupPaths.fromDriveTop(folder, mount: drive.mountPath), drive.containsListingFolder(folder),
            let read = read(folder, stop: stop), drive.containsListingFolder(folder), stop?.value != true
        else { return nil }
        if read.isWhole { record(drive.id, folder: relative, files: read.files) }
        PartFile.removeCutOff(read.cutOff)
        return read
    }

    /// Every file under a folder on a drive, by its path from the folder, leaving out what macOS and Headroom keep there for
    /// themselves. Nil when it was stopped. Folders are read side by side, as reading one waits on the drive.
    static func read(_ folder: String, stop: LockedFlag? = nil) -> Read? {
        let walk = FolderWalk(top: folder)
        DispatchQueue.concurrentPerform(iterations: walk.workers) { _ in walk.work(stop: stop) }
        if stop?.value == true { return nil }
        // Something that has gone while its drive is still there is simply gone. Anything else that wouldn't read, or
        // anything at all once the drive isn't there, leaves the listing short.
        let isWhole = walk.couldntRead == 0 && (walk.gone == 0 || DriveMover.driveIsThere(for: folder))
        return Read(files: walk.takeFiles(), isWhole: isWhole, cutOff: walk.cutOff)
    }

    /// Reads a drive's folders on several threads: each takes a folder that's waiting, reads what's in it, and leaves the
    /// folders it found inside for whichever is free. It's done when nothing is waiting and nobody is reading. A folder is
    /// read as a scan reads one, everything in it in one call, with no file looked up by itself.
    private final class FolderWalk: @unchecked Sendable {
        private static let skip: Set<String> = [
            ".DS_Store", ".Trashes", ".fseventsd", ".Spotlight-V100", ".TemporaryItems", ".DocumentRevisions-V100",
        ]
        let workers = max(1, min(8, ProcessInfo.processInfo.activeProcessorCount))
        private let condition = NSCondition()
        private var waiting: [(path: String, rel: String)]
        private var reading = 0
        private var parts: [[String: DriveListing.File]] = []
        /// Folders and files that weren't there when they were asked for, and ones that wouldn't read for another reason.
        private(set) var gone = 0
        private(set) var couldntRead = 0
        private(set) var cutOff: [String] = []

        init(top: String) { waiting = [(top, "")] }

        /// Called once after all workers finish. Reuse the largest table and let each other table go as
        /// it is consumed. A flat folder normally needs no merge or second allocation at all.
        func takeFiles() -> [String: DriveListing.File] {
            guard let largest = parts.indices.max(by: { parts[$0].count < parts[$1].count }) else { return [:] }
            var all = parts.remove(at: largest)
            let remaining = parts.reduce(0) { $0 + $1.count }
            if remaining == 0 { return all }
            all.reserveCapacity(all.count + remaining)
            while let part = parts.popLast() { all.merge(part) { first, _ in first } }
            return all
        }

        func work(stop: LockedFlag?) {
            var mine: [String: DriveListing.File] = [:]
            var gone = 0, couldntRead = 0
            var cutOff: [String] = []
            /// Counts something that didn't read, by why.
            func failed(_ why: Int32) { if why == ENOENT { gone += 1 } else { couldntRead += 1 } }
            let size = 64 << 10
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
            defer { buffer.deallocate() }
            var wanted = attrlist()
            wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
            wanted.commonattr = attrReturned | attrError | attrName | attrObjType | attrModTime
            wanted.fileattr = attrFileAllocSize | attrFileDataLength
            while let (path, rel) = next() {
                var inside: [(path: String, rel: String)] = []
                // The folder asked for may be reached by a link. One found inside it isn't.
                let fd = stop?.value == true ? -1 : open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | (rel.isEmpty ? 0 : O_NOFOLLOW))
                if fd < 0, stop?.value != true { failed(errno) }
                while fd >= 0, stop?.value != true {
                    let count = getattrlistbulk(fd, &wanted, buffer, size, optionNoFollow)
                    if count < 0, errno == EINTR { continue }
                    if count < 0 { failed(errno) }
                    if count <= 0 { break }
                    var entry = UnsafeRawPointer(buffer)
                    for _ in 0..<count {
                        let length = entry.loadUnaligned(as: UInt32.self)
                        defer { entry += Int(length) }
                        var p = entry + 4
                        let common = p.loadUnaligned(as: UInt32.self)
                        let ofFile = (p + 12).loadUnaligned(as: UInt32.self)
                        p += 20
                        if common & attrError != 0 {
                            let why = p.loadUnaligned(as: Int32.self)
                            if why != 0 {
                                failed(why)
                                continue
                            }
                            p += 4
                        }
                        guard common & attrName != 0, common & attrObjType != 0 else {
                            failed(EIO)
                            continue
                        }
                        let name = String(cString: (p + Int(p.loadUnaligned(as: Int32.self))).assumingMemoryBound(to: CChar.self))
                        let type = (p + 8).loadUnaligned(as: UInt32.self)
                        p += 12
                        if Self.skip.contains(name) || name.hasPrefix("._") { continue }
                        if PartFile.isOne(name) {
                            cutOff.append(path + "/" + name)
                            continue
                        }
                        let here = rel.isEmpty ? name : rel + "/" + name
                        if type == objTypeDirectory {
                            inside.append((path + "/" + name, here))
                        } else if type == objTypeRegular {
                            var file = DriveListing.File(size: 0, allocated: 0, modified: 0)
                            if common & attrModTime != 0 {
                                file.modified = UInt32(clamping: p.loadUnaligned(as: Int.self))
                                p += 16
                            }
                            if ofFile & attrFileAllocSize != 0 {
                                file.allocated = UInt64(max(p.loadUnaligned(as: Int64.self), 0))
                                p += 8
                            }
                            if ofFile & attrFileDataLength != 0 { file.size = UInt64(max(p.loadUnaligned(as: Int64.self), 0)) }
                            mine[here] = file
                        }
                    }
                }
                if fd >= 0 { close(fd) }
                done(adding: stop?.value == true ? [] : inside)
            }
            condition.lock()
            parts.append(mine)
            self.gone += gone
            self.couldntRead += couldntRead
            self.cutOff += cutOff
            condition.unlock()
        }

        /// A folder to read, or nil when there are none left and none still being read.
        private func next() -> (String, String)? {
            condition.lock()
            defer { condition.unlock() }
            while waiting.isEmpty {
                if reading == 0 { return nil }
                condition.wait()
            }
            reading += 1
            return waiting.removeLast()
        }

        private func done(adding folders: [(path: String, rel: String)]) {
            condition.lock()
            waiting.append(contentsOf: folders)
            reading -= 1
            condition.broadcast()
            condition.unlock()
        }
    }

    /// Keeps what was read under a folder of a drive.
    static func record(_ drive: String, folder: String, files: [String: DriveListing.File], at date: Date = Date()) {
        do {
            try DriveListingStore(drive: drive, directory: self.folder).record(files, under: folder, at: date)
        } catch {
            Logger(subsystem: "Headroom", category: "Drive listings").error("Could not save the drive listing: \(error.localizedDescription)")
        }
    }
}
