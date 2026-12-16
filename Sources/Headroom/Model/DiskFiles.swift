import Foundation

/// Which disk each name's files are for. The saved map, the snapshots, the free-space points and the list of big files are
/// named after the disk, so two disks with one name would share them. The first disk to save under a name has it, and
/// `disks.json` says which that is. Another disk with that name gets files of its own, with the start of its ID after the
/// name. A collision on that prefix uses the full storage key. A disk with no ID (some network disks) is filed under its name alone, as every disk was before.
enum DiskFiles {
    private static let lock = NSLock()

    static func recordURL(in folder: URL) -> URL { folder.appendingPathComponent("disks.json") }

    /// Read each time: it's a few lines, asked about a few times a scan, and another copy of the app may have added to it.
    private static func owners(in folder: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: recordURL(in: folder)) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    /// The part of a file's name that says which disk it's for. Until a disk has saved under a name, files already there
    /// count as its own: they were written before disks were told apart.
    static func name(for disk: String, id: String?, in folder: URL = AppData.folder) -> String {
        guard let id else { return History.safe(disk) }
        return key(for: disk, id: id, owners: owners(in: folder))
    }

    private static func key(for disk: String, id: String, owners: [String: String]) -> String {
        let plain = History.safe(disk)
        guard let owner = owners[plain], owner != id else { return plain }
        let short = plain + "-" + History.safe(String(id.prefix(8)))
        guard let other = owners[short], other != id else { return short }
        return plain + "-" + StorageKey.forDrive(id)
    }

    /// Reserve both plain and suffixed names, so drives with matching ID prefixes cannot overwrite one another.
    static func claim(_ disk: String, id: String?, in folder: URL = AppData.folder) {
        guard let id else { return }
        lock.lock()
        defer { lock.unlock() }
        var owners = owners(in: folder)
        let name = key(for: disk, id: id, owners: owners)
        guard owners[name] == nil else { return }
        owners[name] = id
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        if let data = try? encoder.encode(owners) { try? data.write(to: recordURL(in: folder), options: .atomic) }
    }
}
