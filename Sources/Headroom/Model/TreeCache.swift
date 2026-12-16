import Compression
import Foundation

/// The last scan, whole: so the map is on screen the moment the window opens, and so the next refresh only has to read what
/// has changed since. Its rows of numbers are kept as the tree keeps them, each different one once, and its totals are added
/// up again when it's read, which is quicker than reading them. It's compressed in pieces, on every core at once.
enum TreeCache {
    private struct Meta: Codable {
        var volumeName: String
        var volumeID: String?
        var capacity: UInt64
        var free: UInt64
        var rootPath: String
        var home: UInt32
        var freeNode: UInt32
        var hiddenNode: UInt32
        var scanSeconds: Double
        var finishedAt: Date
        var displayNames: [String: String]
        var journal: ChangeJournal.Place?
        var fullReadAt: Date
        var readGuarded: Bool
        /// The build that wrote it. Another build may sort things differently, so then its map is shown, never refreshed.
        var build: String
        /// The rule book that numbered its rules (`RuleBook.fingerprint`). Under another one, the map isn't shown at all.
        var ruleBook: UInt64
    }

    /// Changes whenever the layout of a saved scan does, so an old file is simply ignored.
    private static let magic: UInt64 = 0x4852_4F4F_4D30_3038
    /// Each format fixes the uncompressed piece size. Smaller independent pieces keep the cores busy
    /// on medium-sized maps. Existing 1 MiB caches can still be opened without rescanning.
    enum Format: UInt64 {
        case v3 = 0x4852_4F4F_4D5A_3033
        case v4 = 0x4852_4F4F_4D5A_3034

        var pieceBytes: Int { self == .v3 ? 1 << 20 : 1 << 19 }

        func pieces(of base: UnsafeRawPointer?, _ bytes: Int) -> [UnsafeRawBufferPointer] {
            guard let base, bytes > 0 else { return [] }
            return stride(from: 0, to: bytes, by: pieceBytes).map { UnsafeRawBufferPointer(start: base + $0, count: min(pieceBytes, bytes - $0)) }
        }
    }

    /// In a part's length: it's kept as it is, because packing didn't make it smaller.
    private static let asIs: UInt64 = 1 << 63
    static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "" }

    static func url(for facts: VolumeFacts, in folder: URL = AppData.folder) -> URL {
        folder.appendingPathComponent("last-" + DiskFiles.name(for: facts.name, id: facts.id, in: folder) + ".scan")
    }

    /// What's packed, to be let go once it's written.
    private struct Packed {
        var bytes: UnsafeMutablePointer<UInt8>
        var count: Int
        var asIs: Bool
    }

    /// Never fails: what can't be made smaller is kept as it is.
    private static func pack(_ raw: UnsafeRawBufferPointer) -> Packed {
        let out = UnsafeMutablePointer<UInt8>.allocate(capacity: max(raw.count, 1))
        guard let base = raw.baseAddress, raw.count > 0 else { return Packed(bytes: out, count: 0, asIs: true) }
        let used = compression_encode_buffer(out, raw.count, base.assumingMemoryBound(to: UInt8.self), raw.count, nil, COMPRESSION_LZFSE)
        if used > 0, used < raw.count { return Packed(bytes: out, count: used, asIs: false) }
        memcpy(out, base, raw.count)
        return Packed(bytes: out, count: raw.count, asIs: true)
    }

    /// Exactly as many bytes as `target` has room for, or it isn't what was saved.
    private static func unpack(_ packed: UnsafeRawBufferPointer, asIs: Bool, into target: UnsafeMutableRawBufferPointer) -> Bool {
        guard let from = packed.baseAddress, let to = target.baseAddress, target.count > 0 else { return target.count == 0 && packed.count == 0 }
        if asIs {
            guard packed.count == target.count else { return false }
            memcpy(to, from, target.count)
            return true
        }
        let got = compression_decode_buffer(
            to.assumingMemoryBound(to: UInt8.self), target.count, from.assumingMemoryBound(to: UInt8.self), packed.count, nil, COMPRESSION_LZFSE)
        return got == target.count
    }

    static func save(_ tree: DiskTree, for facts: VolumeFacts, rules: RuleBook, in folder: URL = AppData.folder, format: Format = .v4) {
        let n = tree.count
        guard n > 0, let stats = tree.packedStats else { return }
        var display: [String: String] = [:]
        for (id, name) in tree.displayNames { display[String(id)] = name }
        let meta = Meta(
            volumeName: tree.volumeName, volumeID: facts.id, capacity: tree.capacityBytes, free: tree.freeBytes, rootPath: tree.rootPath,
            home: tree.home,
            freeNode: tree.free, hiddenNode: tree.hidden, scanSeconds: tree.scanSeconds, finishedAt: tree.finishedAt,
            displayNames: display, journal: tree.journal, fullReadAt: tree.fullReadAt, readGuarded: tree.readGuarded, build: build,
            ruleBook: rules.fingerprint)
        guard let metaData = try? JSONEncoder().encode(meta) else { return }
        let header: [UInt64] = [
            magic, UInt64(n), UInt64(stats.rowCount), UInt64(tree.nameBytes), UInt64(tree.links.count),
            UInt64(tree.singleLinks.count), UInt64(metaData.count),
        ]
        var head = header.withUnsafeBytes { Data($0) }
        head.append(metaData)

        tree.links.withUnsafeBytes { links in
            tree.singleLinks.withUnsafeBytes { singles in
                let parts =
                    format.pieces(of: tree.nodes, n * MemoryLayout<Node>.stride) + format.pieces(of: stats.index, n * MemoryLayout<UInt32>.stride)
                    + format.pieces(of: stats.rows, stats.rowCount * DiskTree.statStride * MemoryLayout<UInt32>.stride)
                    + format.pieces(of: tree.names, tree.nameBytes) + format.pieces(of: links.baseAddress, links.count)
                    + format.pieces(of: singles.baseAddress, singles.count)
                let packedHead = head.withUnsafeBytes { pack($0) }
                let packed = UnsafeMutablePointer<Packed>.allocate(capacity: max(parts.count, 1))
                defer {
                    packedHead.bytes.deallocate()
                    for i in 0..<parts.count { packed[i].bytes.deallocate() }
                    packed.deallocate()
                }
                // Each piece writes only its own place.
                nonisolated(unsafe) let places = packed
                parts.withUnsafeBufferPointer { parts in
                    nonisolated(unsafe) let parts = parts
                    DispatchQueue.concurrentPerform(iterations: parts.count) { i in places[i] = pack(parts[i]) }
                }
                var table: [UInt64] = [
                    format.rawValue, UInt64(head.count), UInt64(packedHead.count) | (packedHead.asIs ? asIs : 0), UInt64(parts.count),
                ]
                for i in 0..<parts.count { table.append(UInt64(packed[i].count) | (packed[i].asIs ? asIs : 0)) }

                // It only replaces the old one once it's all there.
                DiskFiles.claim(facts.name, id: facts.id, in: folder)
                let target = url(for: facts, in: folder)
                // A save can overlap another volume update. A unique name means a failed save can only
                // remove its own incomplete file, never the other writer's.
                let temporary = target.appendingPathExtension("new-" + UUID().uuidString)
                let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
                guard fd >= 0 else { return }
                let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                var renamed = false
                defer { if !renamed { try? FileManager.default.removeItem(at: temporary) } }
                var ok = true
                func write(_ bytes: UnsafeRawBufferPointer) {
                    guard ok else { return }
                    do { try file.write(contentsOf: bytes) } catch { ok = false }
                }
                table.withUnsafeBytes(write)
                write(UnsafeRawBufferPointer(start: packedHead.bytes, count: packedHead.count))
                for i in 0..<parts.count { write(UnsafeRawBufferPointer(start: packed[i].bytes, count: packed[i].count)) }
                guard (try? file.close()) != nil else { return }
                if ok, rename(temporary.path, target.path) == 0 { renamed = true }
            }
        }
    }

    static func load(for facts: VolumeFacts, rules: RuleBook, in folder: URL = AppData.folder) -> DiskTree? {
        guard let data = try? Data(contentsOf: url(for: facts, in: folder), options: .alwaysMapped), data.count > 32 else { return nil }
        let tree = data.withUnsafeBytes { file -> DiskTree? in
            guard let format = Format(rawValue: file.loadUnaligned(fromByteOffset: 0, as: UInt64.self)) else { return nil }
            return read(file, format: format, volumeID: facts.id, rules: rules)
        }
        tree?.volumeID = facts.id
        return tree
    }

    private static func read(_ file: UnsafeRawBufferPointer, format: Format, volumeID: String?, rules: RuleBook) -> DiskTree? {
        func word(_ at: Int) -> UInt64 { file.loadUnaligned(fromByteOffset: at * 8, as: UInt64.self) }
        let headBytes = word(1), headPacked = word(2), partCount = word(3)
        // Sizes past these aren't a map's: a file cut short, or not one of these, is left at once.
        guard headBytes >= 56, headBytes < 1 << 27, partCount < 1 << 24, 32 + Int(partCount) * 8 <= file.count else { return nil }
        let partsAt = 32 + Int(partCount) * 8 + Int(headPacked & ~asIs & 0xFFFF_FFFF)
        guard headPacked & ~asIs < 1 << 27, partsAt <= file.count else { return nil }
        var head = [UInt8](repeating: 0, count: Int(headBytes))
        let headRead = head.withUnsafeMutableBytes {
            unpack(UnsafeRawBufferPointer(rebasing: file[(32 + Int(partCount) * 8)..<partsAt]), asIs: headPacked & asIs != 0, into: $0)
        }
        guard headRead else { return nil }
        let header = head.withUnsafeBytes { raw in (0..<7).map { raw.loadUnaligned(fromByteOffset: $0 * 8, as: UInt64.self) } }
        guard header[0] == magic else { return nil }
        // Sizes past this aren't a map's, and couldn't even be made into numbers here.
        guard header.dropFirst().allSatisfy({ $0 < 1 << 40 }), header.dropFirst().allSatisfy({ $0 <= UInt64(Int.max) }) else { return nil }
        let count = Int(header[1]), rowCount = Int(header[2]), nameBytes = Int(header[3]), linkCount = Int(header[4])
        let singleCount = Int(header[5]), metaBytes = Int(header[6])
        // A row of numbers can be one node's own after the tree was changed by hand, so there can be up to twice as many.
        guard count > 0, count < DiskTree.capacity, rowCount > 0, rowCount <= 2 * count + 1, nameBytes < DiskTree.namesCapacity,
            linkCount < DiskTree.capacity,
            singleCount < DiskTree.capacity, metaBytes < 1 << 26, metaBytes == head.count - 56
        else { return nil }
        guard let meta = try? JSONDecoder().decode(Meta.self, from: Data(head[56...])), meta.ruleBook == rules.fingerprint,
            meta.volumeID == nil || meta.volumeID == volumeID
        else { return nil }
        let tree = DiskTree()
        let stats = tree.roomForPackedStats(rowCount: rowCount, nodes: count)
        let common =
            format.pieces(of: tree.nodes, count * MemoryLayout<Node>.stride) + format.pieces(of: stats.index, count * MemoryLayout<UInt32>.stride)
            + format.pieces(of: stats.rows, rowCount * DiskTree.statStride * MemoryLayout<UInt32>.stride)
            + format.pieces(of: tree.readNames(nameBytes), nameBytes)
        // Link records contain only fixed-width values. Decode directly into both final arrays. No storage
        // escapes the initializers until all parallel writes have completed successfully.
        var complete = false
        tree.links = Array(unsafeUninitializedCapacity: linkCount) { links, linkEnd in
            tree.singleLinks = Array(unsafeUninitializedCapacity: singleCount) { singles, singleEnd in
                let targets =
                    common + format.pieces(of: links.baseAddress, linkCount * MemoryLayout<LinkRecord>.stride)
                    + format.pieces(of: singles.baseAddress, singleCount * MemoryLayout<LinkRecord>.stride)
                guard unpackParts(file, format: format, partCount: Int(partCount), partsAt: partsAt, targets: targets) else { return }
                linkEnd = linkCount
                singleEnd = singleCount
                complete = true
            }
        }
        guard complete else { return nil }
        tree.count = count
        tree.volumeName = meta.volumeName
        tree.capacityBytes = meta.capacity
        tree.freeBytes = meta.free
        tree.rootPath = meta.rootPath
        tree.home = meta.home
        tree.free = meta.freeNode
        tree.hidden = meta.hiddenNode
        tree.scanSeconds = meta.scanSeconds
        tree.finishedAt = meta.finishedAt
        tree.fullReadAt = meta.fullReadAt
        tree.readGuarded = meta.readGuarded
        // Only a map written by this build can be refreshed, because only then do its rules match.
        tree.journal = meta.build == build ? meta.journal : nil
        tree.isWhole = true
        for (key, name) in meta.displayNames { if let id = UInt32(key) { tree.displayNames[id] = name } }
        guard isSound(tree, count: count, rowCount: rowCount, nameBytes: nameBytes, index: stats.index) else { return nil }
        return tree.restoreSums() ? tree : nil
    }

    private static func unpackParts(
        _ file: UnsafeRawBufferPointer, format: Format, partCount: Int, partsAt: Int, targets: [UnsafeRawBufferPointer]
    ) -> Bool {
        guard targets.count == partCount else { return false }
        var starts = [Int](repeating: partsAt, count: targets.count + 1)
        for i in 0..<targets.count {
            let length = file.loadUnaligned(fromByteOffset: (4 + i) * 8, as: UInt64.self) & ~asIs
            guard length > 0, length <= UInt64(format.pieceBytes) else { return false }
            starts[i + 1] = starts[i] + Int(length)
        }
        guard starts[targets.count] <= file.count else { return false }
        let failed = LockedFlag()
        targets.withUnsafeBufferPointer { targets in
            starts.withUnsafeBufferPointer { starts in
                nonisolated(unsafe) let targets = targets, starts = starts, file = file
                DispatchQueue.concurrentPerform(iterations: targets.count) { i in
                    let packed = UnsafeRawBufferPointer(rebasing: file[starts[i]..<starts[i + 1]])
                    let kept = file.loadUnaligned(fromByteOffset: (4 + i) * 8, as: UInt64.self) & asIs != 0
                    if !unpack(packed, asIs: kept, into: UnsafeMutableRawBufferPointer(mutating: targets[i])) { failed.value = true }
                }
            }
        }
        return !failed.value
    }

    /// A damaged file can hold any numbers at all. Everything that points at something else has to point inside the map,
    /// and every folder comes before what's in it, as a scan writes them, so climbing to the top always ends.
    private static func isSound(_ tree: DiskTree, count: Int, rowCount: Int, nameBytes: Int, index: UnsafeMutablePointer<UInt32>) -> Bool {
        let nodes = tree.nodes
        for i in 0..<count {
            let n = nodes[i]
            let validParent = i == 0 ? n.parent == 0 : Int(n.parent) < i
            guard validParent, Int(n.firstChild) < count, Int(n.nextSibling) < count,
                Int(n.nameOffset) + Int(n.nameLength) <= nameBytes, Int(index[i] & ~DiskTree.ownRow) < rowCount
            else { return false }
        }
        // restoreSums checks each folder's child list as it assigns traversal positions.
        guard Int(tree.home) < count, Int(tree.free) < count, Int(tree.hidden) < count else { return false }
        guard let flag = MemoryLayout<LinkRecord>.offset(of: \.counted) else { return false }
        for records in [tree.links, tree.singleLinks] {
            let valid = records.withUnsafeBytes { raw in
                for i in records.indices {
                    // An arbitrary byte is not a valid Swift Bool. Validate its representation first.
                    guard raw[i * MemoryLayout<LinkRecord>.stride + flag] <= 1 else { return false }
                    let link = records[i]
                    guard Int(link.dir) < count, Int(link.file) < count, Int(link.kind) < Kind.count,
                        nodes[Int(link.dir)].has(NodeFlag.directory)
                    else { return false }
                    if link.counted, link.file != 0, nodes[Int(link.file)].parent != link.dir { return false }
                }
                return true
            }
            if !valid { return false }
        }
        return true
    }
}
