import Foundation

/// What's on a disk, in as few bytes as can answer "is this file there?", even when that disk is unplugged.
enum DiskIndex {
    struct Entry: Codable, Sendable {
        var disk: String
        var size: UInt64
        /// When this disk was last read, because that's as far as it's known.
        var readAt: Date = .distantPast
    }

    private struct File: Codable {
        var disk: String
        var files: [String: UInt64]
        var readAt: Date?
        /// Optional extensions keep earlier name-to-size indexes readable in either direction.
        var volumeID: String?
        var otherSizes: [String: Set<UInt64>]?
    }

    private static func url(_ volume: String, id: String?, in folder: URL) -> URL {
        folder.appendingPathComponent("index-" + DiskFiles.name(for: volume, id: id, in: folder) + ".json")
    }

    /// Big files only, by name. Called when a scan has finished.
    @discardableResult
    static func save(_ tree: DiskTree, in folder: URL = AppData.folder) -> Bool {
        var files: [String: UInt64] = [:]
        var otherSizes: [String: Set<UInt64>] = [:]
        let nodes = tree.nodes
        for i in 1..<max(tree.count, 1) {
            let n = nodes[i]
            guard !n.has(NodeFlag.directory), !n.has(NodeFlag.synthetic) else { continue }
            let size = max(n.bytes, n.aliasBytes)
            guard size >= 50_000_000 else { continue }
            // A copy in the Trash isn't a copy to count on.
            if let path = tree.path(UInt32(i)), Cleaner.isInTrash(path) { continue }
            let name = tree.rawName(UInt32(i)).lowercased()
            if let previous = files[name] {
                if previous != size { otherSizes[name, default: []].insert(size) }
            } else {
                files[name] = size
            }
        }
        let index = File(
            disk: tree.volumeName, files: files, readAt: Date(), volumeID: tree.volumeID, otherSizes: otherSizes.isEmpty ? nil : otherSizes)
        guard let data = try? JSONEncoder().encode(index) else { return false }
        DiskFiles.claim(tree.volumeName, id: tree.volumeID, in: folder)
        return (try? data.write(to: url(tree.volumeName, id: tree.volumeID, in: folder), options: .atomic)) != nil
    }

    /// How long ago this disk was last read, in seconds.
    static func age(of volume: VolumeFacts, in folder: URL = AppData.folder) -> TimeInterval {
        let file = url(volume.name, id: volume.id, in: folder)
        guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey]), let date = values.contentModificationDate else {
            return .infinity
        }
        return Date().timeIntervalSince(date)
    }

    /// Every disk there's a list for, and everything known about every disk but this one. Each list is read once for both.
    /// This disk's list is told by its file, so another disk with its name still counts as elsewhere.
    static func load(besides tree: DiskTree, in folder: URL = AppData.folder) -> (disks: [String], elsewhere: [String: [Entry]]) {
        let own = url(tree.volumeName, id: tree.volumeID, in: folder).lastPathComponent
        var disks: [String] = []
        var elsewhere: [String: [Entry]] = [:]
        let names = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in names where file.lastPathComponent.hasPrefix("index-") {
            guard let data = try? Data(contentsOf: file), let index = try? JSONDecoder().decode(File.self, from: data) else { continue }
            disks.append(index.disk)
            if let volumeID = index.volumeID, let ours = tree.volumeID {
                guard volumeID != ours else { continue }
            } else if file.lastPathComponent == own || index.disk == tree.volumeName {
                // An older or temporarily unidentifiable volume can have both a suffixed and an
                // unsuffixed index. Never use an ambiguous match to suggest that a second copy exists.
                continue
            }
            for (name, size) in index.files {
                let date = index.readAt ?? .distantPast
                elsewhere[name, default: []].append(Entry(disk: index.disk, size: size, readAt: date))
                if let sizes = index.otherSizes?[name] {
                    for other in sizes where other != size {
                        elsewhere[name, default: []].append(Entry(disk: index.disk, size: other, readAt: date))
                    }
                }
            }
        }
        return (disks, elsewhere)
    }
}
