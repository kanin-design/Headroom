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
    }

    static func names(in folder: URL = AppData.folder) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("index-") }.compactMap { file in
            (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }?.disk
        }
    }
}
