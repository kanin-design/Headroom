import Darwin
import Foundation
import Synchronization

/// Files with the same bytes, for Copies. Only files big enough to have a piece of their own on the map are looked at, because
/// that's where the space is.
///
/// Size comes first, straight from the map, so most files are never opened. Files of one size are then read side by side in
/// growing pieces: the first 16 KB, the last 16 KB, then 64 KB, 256 KB, 1 MB and 4 MB at a time. A file drops out the moment
/// its bytes differ from every other's, so most cost one small read. What's left at the end is the
/// same byte for byte, with no hash to take on trust. Nothing is read through the file cache, so what you have open stays fast.
enum Duplicates {
    /// Files with exactly the same bytes, in the tree's order. `size` is the length of one of them.
    struct Found: Equatable, Sendable {
        var size: UInt64
        var nodes: [UInt32]
    }

    /// The files that share one size on the map, so that some of them might be the same.
    struct Work: Sendable {
        var bytes: UInt64
        var files: [File]
        /// What reading them all could give back, so the biggest wins come first.
        var potential: UInt64 { bytes &* UInt64(max(files.count - 1, 0)) }
    }

    struct File: Sendable {
        var node: UInt32
        var path: String
        var modTime: UInt32
    }

    /// The smallest file looked at: the size at which a file gets a node of its own.
    static let smallest: UInt64 = 1 << 20

    /// Files of the same size where at least two might be the same, biggest wins first. On the startup disk only your own
    /// folders count, the ones Free Up's names apply in. On any other disk, all of it does, except the inside of apps and
    /// other packages. Hard links and clones counted somewhere else are left out: they already take no room.
    static func work(in tree: DiskTree, rules: RuleBook, stop: LockedFlag? = nil) -> [Work] {
        let nodes = tree.nodes
        let onBoot = tree.isBoot
        var bySize: [UInt64: [UInt32]] = [:]
        let skip = NodeFlag.directory | NodeFlag.synthetic | NodeFlag.alias | NodeFlag.gone | NodeFlag.hidden
        for i in 1..<max(tree.count, 1) {
            if i & 4095 == 0, stop?.value == true { return [] }
            let n = nodes[i]
            guard n.flags & skip == 0, n.bytes >= smallest else { continue }
            let parent = nodes[Int(n.parent)]
            if onBoot {
                guard parent.has(NodeFlag.projects) else { continue }
            } else if isInsidePackage(UInt32(i), tree: tree, rules: rules) {
                continue
            }
            bySize[n.bytes, default: []].append(UInt32(i))
        }
        var work: [Work] = []
        for (bytes, group) in bySize where group.count >= 2 {
            guard stop?.value != true else { return [] }
            // The pass over nodes above already appends in increasing node order.
            let files = group.compactMap { node -> File? in
                guard let path = tree.path(node) else { return nil }
                return File(node: node, path: path, modTime: nodes[Int(node)].modTime)
            }
            if files.count >= 2 { work.append(Work(bytes: bytes, files: files)) }
        }
        return work.sorted { ($0.potential, $0.bytes) > ($1.potential, $1.bytes) }
    }

    static func isInsidePackage(_ node: UInt32, tree: DiskTree, rules: RuleBook) -> Bool {
        tree.isInsidePackage(
            node,
            isPackage: { folder in
                let n = tree.nodes[Int(folder)]
                return rules.isPackage(UnsafePointer(tree.names + Int(n.nameOffset)), Int(n.nameLength))
            })
    }

    /// How far a search has got, for the panel. Written by the reading threads, read by anyone.
    final class Progress: Sendable {
        let bytesRead = Atomic<UInt64>(0)
        let groupsDone = Atomic<Int>(0)
        let groupsTotal: Int
        init(groupsTotal: Int) { self.groupsTotal = groupsTotal }
    }

    /// Reads the work on a few threads at once, biggest first, and calls `done` from them with each group's sets as soon as
    /// it's sure. A group that was stopped halfway isn't reported, so nothing half-read is ever taken as an answer.
    static func find(_ work: [Work], threads: Int, stop: LockedFlag, progress: Progress, done: @Sendable @escaping (Int, [Found]) -> Void) {
        inspect(work, threads: threads, stop: stop, progress: progress) { at, sets, _ in done(at, sets) }
    }

    /// Missing, unreadable or changing files must be retried. They are not evidence of a unique file.
    static func inspect(_ work: [Work], threads: Int, stop: LockedFlag, progress: Progress, done: @Sendable (Int, [Found], Bool) -> Void) {
        guard !work.isEmpty else { return }
        let next = Atomic<Int>(0)
        let count = max(1, min(threads, work.count))
        DispatchQueue.concurrentPerform(iterations: count) { _ in
            while !stop.value {
                let at = next.add(1, ordering: .relaxed).oldValue
                guard at < work.count else { return }
                var complete = true
                let sets = split(work[at].files, stop: stop, progress: progress, complete: &complete)
                if stop.value { return }
                done(at, sets, complete)
                progress.groupsDone.add(1, ordering: .relaxed)
            }
        }
    }

    // MARK: Reading

    /// A file that's only in iCloud: reading it would download it.
    private static let dataless: UInt32 = 0x4000_0000

    private struct Handle {
        let file: File
        var fd: Int32 = -1
        let version: FileVersion
        var size: Int64 { version.size }
    }

    /// The pieces to compare, in order: the start, the end, then the middle in growing steps. The end goes early because
    /// that's where many files that start the same way differ, such as films whose index is written last.
    static func pieces(of size: Int64) -> [(offset: Int64, length: Int)] {
        let edge: Int64 = 16 << 10
        var out: [(Int64, Int)] = [(0, Int(min(edge, size)))]
        guard size > edge else { return out }
        let tailStart = max(edge, size - edge)
        out.append((tailStart, Int(size - tailStart)))
        var at = edge
        var step: Int64 = 64 << 10
        while at < tailStart {
            let length = min(step, tailStart - at)
            out.append((at, Int(length)))
            at += length
            step = min(step * 4, 4 << 20)
        }
        return out
    }

    /// The files that are the same as at least one other, in sets. Files that change, move or vanish while they're read drop out.
    static func split(_ files: [File], stop: LockedFlag, progress: Progress) -> [Found] {
        var complete = true
        return split(files, stop: stop, progress: progress, complete: &complete)
    }

    private static func split(_ files: [File], stop: LockedFlag, progress: Progress, complete: inout Bool) -> [Found] {
        var handles: [Handle] = []
        handles.reserveCapacity(files.count)
        for file in files {
            if stop.value { return [] }
            var st = stat()
            guard lstat(file.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_flags & dataless == 0, st.st_size > 0 else {
                complete = false
                continue
            }
            handles.append(Handle(file: file, version: FileVersion(st)))
        }
        // A few files stay open from one piece to the next. Many are opened for each piece, so a big set can't use up the
        // files the app may have open.
        let keepOpen = handles.count <= 8
        defer { for h in handles where h.fd >= 0 { close(h.fd) } }

        var bySize: [Int64: [Int]] = [:]
        for (at, h) in handles.enumerated() { bySize[h.size, default: []].append(at) }
        var out: [Found] = []
        for (size, members) in bySize where members.count >= 2 {
            var live: [[Int]] = [members]
            for piece in pieces(of: size) {
                if stop.value { return [] }
                var next: [[Int]] = []
                for group in live {
                    next += splitOnce(group, piece, &handles, keepOpen: keepOpen, progress: progress, stop: stop, complete: &complete)
                }
                live = next
                if live.isEmpty { break }
            }
            // Still the same files, unchanged since the first look, after all that reading.
            for group in live {
                let same = group.filter { at in
                    let h = handles[at]
                    return h.version.stillMatches(h.file.path)
                }
                if same.count != group.count { complete = false }
                if same.count >= 2 { out.append(Found(size: UInt64(size), nodes: same.map { handles[$0].file.node }.sorted())) }
            }
        }
        return out
    }

    /// Cache at most 4 MiB of representatives per worker. A large group of files that differ late
    /// otherwise keeps one complete 4 MiB piece per distinct file. A hash is only a lookup hint:
    /// uncached representatives are read again and every candidate is compared byte for byte.
    private static func splitOnce(
        _ group: [Int], _ piece: (offset: Int64, length: Int), _ handles: inout [Handle], keepOpen: Bool,
        progress: Progress, stop: LockedFlag, complete: inout Bool
    ) -> [[Int]] {
        typealias Buffer = UnsafeMutableRawPointer
        let limit = max(1, (4 << 20) / piece.length)
        var kinds: [(bytes: Buffer?, members: [Int])] = []
        var spare = Buffer.allocate(byteCount: piece.length, alignment: 16)
        var reread: Buffer?
        var lastRead: Int?
        defer {
            spare.deallocate()
            reread?.deallocate()
            for kind in kinds { kind.bytes?.deallocate() }
        }
        func load(_ member: Int, into buffer: Buffer) -> Bool {
            guard read(&handles[member], piece, into: buffer, keepOpen: keepOpen) else {
                complete = false
                return false
            }
            progress.bytesRead.add(UInt64(piece.length), ordering: .relaxed)
            return true
        }
        var byHash: [UInt64: [Int]]?
        for at in group {
            if stop.value { return [] }
            guard load(at, into: spare) else { continue }
            // In the common case all pieces agree. Even for large pieces compare the first one
            // directly, without hashing a byte, until another variant actually appears.
            if kinds.count == 1, let first = kinds[0].bytes, memcmp(first, spare, piece.length) == 0 {
                kinds[0].members.append(at)
                continue
            }
            if byHash == nil, kinds.count > manyKinds || kinds.count >= limit {
                var made: [UInt64: [Int]] = [:]
                for (index, kind) in kinds.enumerated() {
                    if let bytes = kind.bytes { made[quickHash(bytes, piece.length), default: []].append(index) }
                }
                byHash = made
            }
            let hash = byHash == nil ? 0 : quickHash(spare, piece.length)
            var match: Int?
            if let byHash {
                for candidate in byHash[hash] ?? [] {
                    let bytes: Buffer
                    if let cached = kinds[candidate].bytes {
                        bytes = cached
                    } else {
                        if reread == nil { reread = Buffer.allocate(byteCount: piece.length, alignment: 16) }
                        guard let reread else { continue }
                        if lastRead != candidate {
                            lastRead = nil
                            guard load(kinds[candidate].members[0], into: reread) else { continue }
                            lastRead = candidate
                        }
                        bytes = reread
                    }
                    if memcmp(bytes, spare, piece.length) == 0 {
                        match = candidate
                        break
                    }
                }
            } else if kinds.count > 1 {
                for index in kinds.indices {
                    if let bytes = kinds[index].bytes, memcmp(bytes, spare, piece.length) == 0 {
                        match = index
                        break
                    }
                }
            }
            if let match {
                kinds[match].members.append(at)
            } else {
                byHash?[hash, default: []].append(kinds.count)
                if kinds.count < limit {
                    kinds.append((spare, [at]))
                    spare = Buffer.allocate(byteCount: piece.length, alignment: 16)
                } else {
                    kinds.append((nil, [at]))
                }
            }
        }
        return kinds.compactMap { $0.members.count >= 2 ? $0.members : nil }
    }

    /// How many different kinds a group can have before they're looked up rather than gone through.
    static let manyKinds = 8

    /// A quick sum of some bytes, only ever used to pick which pieces to compare in full.
    static func quickHash(_ bytes: UnsafeRawPointer, _ count: Int) -> UInt64 {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        var at = 0
        while at + 8 <= count {
            h = (h ^ bytes.loadUnaligned(fromByteOffset: at, as: UInt64.self)) &* 0x9E37_79B9_7F4A_7C15
            h ^= h >> 29
            at += 8
        }
        while at < count {
            h = (h ^ UInt64(bytes.load(fromByteOffset: at, as: UInt8.self))) &* 0x0000_0100_0000_01B3
            at += 1
        }
        return h
    }

    /// One piece of one file. It has to be the same file as at the first look: same disk, same inode, same size and date.
    private static func read(_ h: inout Handle, _ piece: (offset: Int64, length: Int), into buffer: UnsafeMutableRawPointer, keepOpen: Bool) -> Bool {
        if h.fd < 0 {
            let fd = open(h.file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { return false }
            var st = stat()
            guard fstat(fd, &st) == 0, FileVersion(st) == h.version, st.st_flags & dataless == 0
            else {
                close(fd)
                return false
            }
            _ = fcntl(fd, F_NOCACHE, 1)
            h.fd = fd
        }
        defer {
            if !keepOpen {
                close(h.fd)
                h.fd = -1
            }
        }
        var done = 0
        while done < piece.length {
            let got = pread(h.fd, buffer + done, piece.length - done, off_t(piece.offset) + off_t(done))
            if got < 0, errno == EINTR { continue }
            guard got > 0 else { return false }
            done += got
        }
        return true
    }
}

/// What earlier searches found, by path, so a search reads only what has changed since. A file is remembered with its size
/// and date, and with the set it was in, or as different from every other file its size. A group of files of one size is only
/// trusted if every one of them is remembered, unchanged. Kept in the app's own folder, so a search after a relaunch is quick too.
final class DuplicateMemory: @unchecked Sendable {
    struct Entry: Codable {
        var size: UInt64
        var modTime: UInt32
        /// Files with the same number had the same bytes. Zero: it was like none of the others.
        var set: Int
    }

    private let lock = NSLock()
    /// Read from the file the first time anything is asked: read as the app started, it held up the window by 10 ms for
    /// something only Copies uses.
    private lazy var entries: [String: Entry] = {
        let loaded = file.flatMap { try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: $0)) } ?? [:]
        let last = loaded.values.reduce(0) { max($0, $1.set) }
        guard last < Int.max - DiskTree.capacity else { return [:] }
        nextSet = last + 1
        return loaded
    }()
    /// Set when `entries` is read, which everything that uses it does first.
    private var nextSet = 1
    private var dirty = false
    private let writes = Saves.Latest()
    private let file: URL?

    init(file: URL? = AppData.folder.appendingPathComponent("copies.json")) {
        self.file = file
    }

    /// The sets this group was in last time, if nothing about it has changed. Nil: it has to be read.
    func recall(_ work: Duplicates.Work) -> [Duplicates.Found]? {
        lock.lock()
        defer { lock.unlock() }
        var sets: [Int: [UInt32]] = [:]
        for file in work.files {
            guard let e = entries[file.path], e.size == work.bytes, e.modTime == file.modTime else { return nil }
            if e.set != 0 { sets[e.set, default: []].append(file.node) }
        }
        return sets.values.filter { $0.count >= 2 }.map { Duplicates.Found(size: work.bytes, nodes: $0.sorted()) }
    }

    /// What reading this group found. Files in no set were like none of the others.
    func note(_ work: Duplicates.Work, found: [Duplicates.Found]) {
        lock.lock()
        defer { lock.unlock() }
        _ = entries
        dirty = true
        var setOf: [UInt32: Int] = [:]
        for set in found {
            let number = nextSet
            nextSet += 1
            for node in set.nodes { setOf[node] = number }
        }
        for file in work.files {
            entries[file.path] = Entry(size: work.bytes, modTime: file.modTime, set: setOf[file.node] ?? 0)
        }
    }

    /// Only what the map still has, so the file doesn't grow forever.
    func save(keeping paths: Set<String>) {
        lock.lock()
        if entries.count != paths.count || !entries.keys.allSatisfy(paths.contains) {
            entries = entries.filter { paths.contains($0.key) }
            dirty = true
        }
        guard dirty else { lock.unlock(); return }
        dirty = false
        let copy = entries
        lock.unlock()
        guard let file else { return }
        writes.writeCache(copy, to: file)
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }
}
