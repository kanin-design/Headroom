import Foundation

/// The disks you've had plugged in, by name, so something can be planned to move to one that's away.
enum KnownDisks {
    /// As versions up to 0.0.12 wrote it, with a list of the disk's big files, which nothing reads any more.
    private struct Record: Codable, Equatable {
        var disk: String
        var files: [String: UInt64] = [:]
        var volumeID: String?
    }

    static func note(_ volumes: [VolumeFacts], in folder: URL = AppData.folder) {
        for disk in volumes where !disk.isBoot {
            let file = folder.appendingPathComponent("index-" + DiskFiles.name(for: disk.name, id: disk.id, in: folder) + ".json")
            let record = Record(disk: disk.name, volumeID: disk.id)
            if let data = try? Data(contentsOf: file), (try? JSONDecoder().decode(Record.self, from: data)) == record { continue }
            guard let data = try? JSONEncoder().encode(record) else { continue }
            DiskFiles.claim(disk.name, id: disk.id, in: folder)
            try? data.write(to: file, options: .atomic)
        }
        // One that's back is on the list again.
        let left = forgotten(in: folder).subtracting(volumes.map(\.name))
        if left.count < forgotten(in: folder).count { save(forgotten: left, in: folder) }
    }

    static func names(in folder: URL = AppData.folder) -> [String] { records(in: folder).map(\.disk) }

    /// Takes disks off the list until they're connected again. By name too: Plex goes on naming the disks its libraries are on.
    static func forget(_ names: Set<String>, in folder: URL = AppData.folder) {
        for record in records(in: folder) where names.contains(record.disk) { try? FileManager.default.removeItem(at: record.file) }
        save(forgotten: forgotten(in: folder).union(names), in: folder)
    }

    static func forgotten(in folder: URL = AppData.folder) -> Set<String> {
        guard let data = try? Data(contentsOf: forgottenURL(in: folder)) else { return [] }
        return Set((try? JSONDecoder().decode([String].self, from: data)) ?? [])
    }

    private static func forgottenURL(in folder: URL) -> URL { folder.appendingPathComponent("disks-forgotten.json") }

    private static func save(forgotten names: Set<String>, in folder: URL) {
        if let data = try? JSONEncoder().encode(names.sorted()) { try? data.write(to: forgottenURL(in: folder), options: .atomic) }
    }

    private static func records(in folder: URL) -> [(disk: String, file: URL)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("index-") }.compactMap { file in
            (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }.map { ($0.disk, file) }
        }
    }
}
