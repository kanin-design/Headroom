import Darwin
import Foundation
import Synchronization

/// Writes one scan's catalogue. Each scan worker has a lane of its own, which gathers a folder's names as they're read and
/// sends blocks to the file a megabyte at a time, so workers never wait on each other and the file is written in a few
/// hundred calls. A refresh adds to the names its map's catalogue has, unless they've grown to twice what a full read left:
/// then it starts new ones, copying the blocks of the folders it doesn't read.
final class SmallFileWriter: @unchecked Sendable {
    private let volume: String
    private let volumeID: String?
    private let generation: UInt64
    private let folder: URL
    private let base: SmallFileCatalogue?
    private let appending: Bool
    private let storeID: UInt64
    private let fd: Int32
    private let target: URL
    private let end: Atomic<UInt64>
    private let failed = Atomic<Bool>(false)
    private let files = Atomic<UInt64>(0)
    /// For each node, where its folder's block starts, in eighths. Mapped, as the tree's own tables are: only what's used
    /// takes memory, and all of it goes when the scan does.
    private var index: UnsafeMutablePointer<UInt32>?
    private var closed = false

    /// A new catalogue, or, with the one written for the map a refresh starts from, the next one after it.
    init?(
        volume: String, volumeID: String? = nil, refreshing base: SmallFileCatalogue?, in folder: URL = SmallFiles.folder,
        generation: UInt64 = SmallFiles.generation
    ) {
        guard generation == SmallFiles.generation, base == nil || base?.volumeID == volumeID else { return nil }
        self.volume = volume
        self.volumeID = volumeID
        self.generation = generation
        self.folder = folder
        let names = SmallFiles.namesURL(volume, id: volumeID, in: folder)
        // Added to since the last full read by as much as that read wrote: start again, keeping only what's still used.
        if let base, base.namesLength <= 2 * base.baseline + (16 << 20), let (fd, length) = Self.openToAdd(names, id: base.storeID) {
            self.fd = fd
            self.base = base
            appending = true
            storeID = base.storeID
            target = names
            end = Atomic((length + 7) & ~7)
        } else {
            target = names.appendingPathExtension(UUID().uuidString).appendingPathExtension("new")
            let fd = open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            guard fd >= 0 else { return nil }
            var header: [UInt64] = [SmallFiles.namesMagic, UInt64.random(in: 1...UInt64.max)]
            guard header.withUnsafeMutableBytes({ pwrite(fd, $0.baseAddress, 16, 0) }) == 16 else {
                close(fd)
                unlink(target.path)
                return nil
            }
            self.fd = fd
            self.base = base
            appending = false
            storeID = header[1]
            end = Atomic(UInt64(SmallFiles.namesHeader))
        }
        index = vmAlloc(UInt32.self, DiskTree.capacity)
    }

    deinit { abandon() }

    /// The names the map's catalogue was mapped from, to add to, and how long they are. Nil if the file there isn't that one.
    private static func openToAdd(_ url: URL, id: UInt64) -> (Int32, UInt64)? {
        let fd = open(url.path, O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        var header = [UInt64](repeating: 0, count: 2)
        var info = stat()
        guard flock(fd, LOCK_EX | LOCK_NB) == 0, header.withUnsafeMutableBytes({ pread(fd, $0.baseAddress, 16, 0) }) == 16,
            header[0] == SmallFiles.namesMagic, header[1] == id,
            fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size >= SmallFiles.namesHeader
        else {
            close(fd)
            return nil
        }
        return (fd, UInt64(info.st_size))
    }

    /// A lane for one worker. Everything it gathered is written when it's let go of.
    func lane() -> Lane { Lane(self) }

    /// Where the folder a refresh started from had its block, if it had one and these names are added to.
    fileprivate func earlierBlock(_ old: UInt32) -> (at: UInt32, block: UnsafeRawPointer)? {
        appending ? base?.block(for: old) : nil
    }

    /// A folder a refresh read again with the same files in it keeps the block it had.
    fileprivate func reuse(_ id: UInt32, at: UInt32, files: Int) {
        index?[Int(id)] = at
        counted(files)
    }

    /// A folder a refresh copies from the map it started from keeps its block.
    func keep(_ id: UInt32, was old: UInt32, lane: Lane?) {
        guard Int(id) < DiskTree.capacity, let (at, block) = base?.block(for: old) else { return }
        if appending {
            reuse(id, at: at, files: Int(block.load(as: UInt32.self)))
        } else {
            lane?.copy(block, size: SmallFiles.blockSize(block), folder: id)
        }
    }

    /// Writes the index for the map the scan made, and maps both files. Nil when anything couldn't be written.
    func finish(_ tree: DiskTree) -> SmallFileCatalogue? {
        guard !closed, let index, !failed.load(ordering: .relaxed), tree.count > 0, tree.count < DiskTree.capacity,
            generation == SmallFiles.generation, volumeID == tree.volumeID, volume == tree.volumeName
        else {
            abandon()
            return nil
        }
        let length = end.load(ordering: .relaxed)
        let header: [UInt64] = [
            SmallFiles.indexMagic, storeID, UInt64(tree.count), SmallFiles.stamp(tree), length, appending ? base?.baseline ?? length : length,
            files.load(ordering: .relaxed), 0,
        ]
        let indexURL = SmallFiles.indexURL(volume, id: volumeID, in: folder)
        let temporary = indexURL.appendingPathExtension(UUID().uuidString).appendingPathExtension("new")
        let out = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard out >= 0 else { abandon(); return nil }
        defer { unlink(temporary.path) }
        var wrote = header.withUnsafeBytes { Self.write(out, $0.baseAddress, $0.count, at: 0) }
        wrote = wrote && Self.write(out, index, tree.count * 4, at: UInt64(SmallFiles.indexHeader))
        if close(out) != 0 { wrote = false }
        // A block written straight from where it was gathered leaves its last few bytes to the file's end.
        var info = stat()
        guard wrote, fstat(fd, &info) == 0, UInt64(info.st_size) >= length || ftruncate(fd, off_t(length)) == 0 else {
            abandon()
            return nil
        }
        // Publish both names as a pair. A newer full scan may already have replaced the file we appended to.
        let installed = SmallFiles.publish(generation) {
            guard let current = FileVersion(regularFile: target.path), current.isSameFile(as: FileVersion(info)) else { return false }
            if !appending, rename(target.path, SmallFiles.namesURL(volume, id: volumeID, in: folder).path) != 0 { return false }
            return rename(temporary.path, indexURL.path) == 0
        }
        abandon()
        guard installed else { return nil }
        return SmallFileCatalogue.load(volume: volume, for: tree, in: folder)
    }

    /// The scan stopped, or the catalogue was turned off: what was being written goes.
    func abandon() {
        guard !closed else { return }
        closed = true
        close(fd)
        if !appending { unlink(target.path) }
        if let index { vmFree(index, DiskTree.capacity) }
        index = nil
    }

    // MARK: Writing

    /// Room in the names for this many bytes, which a lane fills.
    fileprivate func reserve(_ bytes: Int) -> UInt64 { end.add(UInt64(bytes), ordering: .relaxed).oldValue }

    fileprivate func put(_ p: UnsafeRawPointer, _ count: Int, at: UInt64) {
        if !Self.write(fd, p, count, at: at) { failed.store(true, ordering: .relaxed) }
    }

    fileprivate func point(_ id: UInt32, at: UInt64) {
        // Past what four bytes can number in eighths, 32 GB of names: not a real disk's.
        guard at >> 3 <= UInt64(UInt32.max) else {
            failed.store(true, ordering: .relaxed)
            return
        }
        index?[Int(id)] = UInt32(at >> 3)
    }

    fileprivate func counted(_ n: Int) { files.add(UInt64(n), ordering: .relaxed) }

    private static func write(_ fd: Int32, _ p: UnsafeRawPointer?, _ count: Int, at: UInt64) -> Bool {
        guard let p else { return count == 0 }
        var done = 0
        while done < count {
            let n = pwrite(fd, p + done, count - done, off_t(at) + off_t(done))
            if n <= 0 { return false }
            done += n
        }
        return true
    }

    /// One worker's share of the writing. Only that worker uses it.
    final class Lane {
        private let writer: SmallFileWriter
        // The folder being read: its names, each ended by a zero, and their sizes. Room for a folder of millions of files.
        private var names = Buffer<UInt8>(1 << 28)
        private var sizes = Buffer<UInt16>(1 << 24)
        // Blocks waiting to be written, and the folders they're for with where each starts in them. A bigger block than
        // this goes to the file on its own.
        private var out = Buffer<UInt8>(2 * Lane.flushAt)
        private var pending = Buffer<UInt64>(1 << 16)
        private static let flushAt = 64 << 10

        fileprivate init(_ writer: SmallFileWriter) { self.writer = writer }

        deinit {
            flush()
            // Mapped, so all of it goes back to the system now, not to a heap that keeps it.
            names.free()
            sizes.free()
            out.free()
            pending.free()
        }

        /// A file in the folder being read.
        @inline(__always) func add(_ name: UnsafePointer<UInt8>, _ length: Int, _ bytes: UInt64) {
            guard names.has(room: length + 1), sizes.has(room: 1) else { return }
            (names.p + names.count).update(from: name, count: length)
            names.p[names.count + length] = 0
            names.count += length + 1
            sizes.p[sizes.count] = UInt16(min((bytes + 1023) >> 10, UInt64(UInt16.max)))
            sizes.count += 1
        }

        /// The folder's been read: its names become a block. `old` is the same folder in the map a refresh started from.
        func close(_ folder: UInt32, was old: UInt32) {
            let count = sizes.count, nameBytes = names.count
            guard count > 0 else { return }
            defer {
                names.empty()
                sizes.empty()
            }
            let size = (8 + 2 * count + nameBytes + 7) & ~7
            // How many, then how many bytes of names, as the block starts.
            var head = UInt64(nameBytes) << 32 | UInt64(count)
            // Read again for something else (it has linked files, or changed in the last day), with nothing new: no need
            // to add the same block twice.
            if let earlier = writer.earlierBlock(old), SmallFiles.blockSize(earlier.block) == size, earlier.block.load(as: UInt64.self) == head,
                memcmp(earlier.block + 8, sizes.p, 2 * count) == 0, memcmp(earlier.block + 8 + 2 * count, names.p, nameBytes) == 0
            {
                writer.reuse(folder, at: earlier.at, files: count)
                return
            }
            writer.counted(count)
            // A folder of many files goes to the file straight from where it was gathered. The few bytes that round it up
            // are never written, so they read as the zeros they are.
            if size > Self.flushAt {
                flush()
                let at = writer.reserve(size)
                withUnsafeBytes(of: &head) { if let start = $0.baseAddress { writer.put(start, 8, at: at) } }
                writer.put(sizes.p, 2 * count, at: at + 8)
                writer.put(names.p, nameBytes, at: at + 8 + UInt64(2 * count))
                writer.point(folder, at: at)
                return
            }
            guard makeRoom(size) else { return }
            let block = UnsafeMutableRawPointer(out.p + out.count)
            block.storeBytes(of: head, as: UInt64.self)
            (block + 8).copyMemory(from: sizes.p, byteCount: 2 * count)
            (block + 8 + 2 * count).copyMemory(from: names.p, byteCount: nameBytes)
            let used = 8 + 2 * count + nameBytes
            (block + used).initializeMemory(as: UInt8.self, repeating: 0, count: size - used)
            placed(folder, size)
        }

        /// A block as another catalogue has it, for a folder a refresh copies.
        fileprivate func copy(_ block: UnsafeRawPointer, size: Int, folder: UInt32) {
            writer.counted(Int(block.load(as: UInt32.self)))
            if size > Self.flushAt {
                flush()
                let at = writer.reserve(size)
                writer.put(block, size, at: at)
                writer.point(folder, at: at)
                return
            }
            guard makeRoom(size) else { return }
            UnsafeMutableRawPointer(out.p + out.count).copyMemory(from: block, byteCount: size)
            placed(folder, size)
        }

        /// Room for a block of this size, writing what's waiting first if need be.
        private func makeRoom(_ size: Int) -> Bool {
            if !out.has(room: size) || !pending.has(room: 1) { flush() }
            return out.has(room: size)
        }

        private func placed(_ folder: UInt32, _ size: Int) {
            pending.p[pending.count] = UInt64(folder) << 32 | UInt64(out.count)
            pending.count += 1
            out.count += size
            if out.count >= Self.flushAt { flush() }
        }

        /// Sends what's gathered to the file, in a stretch of its own.
        func flush() {
            guard out.count > 0 else { return }
            let at = writer.reserve(out.count)
            writer.put(out.p, out.count, at: at)
            for k in 0..<pending.count {
                let entry = pending.p[k]
                writer.point(UInt32(entry >> 32), at: at + (entry & 0xFFFF_FFFF))
            }
            out.count = 0
            pending.count = 0
        }
    }
}

/// A run of values in memory mapped for it, as the tree's own tables are: only what's written to takes memory, it never
/// moves as it grows, and all of it goes back to the system when it's let go of.
private struct Buffer<T> {
    let p: UnsafeMutablePointer<T>
    var count = 0
    private let capacity: Int

    init(_ capacity: Int) {
        self.capacity = capacity
        p = vmAlloc(T.self, capacity)
    }

    @inline(__always) func has(room more: Int) -> Bool { count + more <= capacity }

    /// Empty again. What a folder of thousands of files took past the first 64 KB goes back to the system, so ten workers
    /// don't each keep what their biggest folder needed.
    mutating func empty() {
        let used = count * MemoryLayout<T>.stride
        count = 0
        let page = Int(getpagesize())
        let from = ((64 << 10) + page - 1) & ~(page - 1)
        let to = (used + page - 1) & ~(page - 1)
        guard to > from else { return }
        // New pages in place of the old: nothing is kept, and the room is still there.
        _ = mmap(UnsafeMutableRawPointer(p) + from, to - from, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_FIXED | MAP_NORESERVE, -1, 0)
    }

    func free() { vmFree(p, capacity) }
}
