import Foundation

/// A file moved to a drive: where it is now, how big it is, what its contents hash to, and where it was on the Mac.
/// Headroom keeps one for every file it moves (`MovedStore`), which is everything it needs to show the file as a ghost and
/// to bring it back, with the drive unplugged. Unless notes are turned off it's also written where the file was, as a small
/// text file with the same name and `.hrmoved` on the end: the note. A note can be read without Headroom, moves with its
/// folder, and is read on any Mac, where it gets a record of its own.
struct MovedNote: Codable, Equatable, Hashable, Sendable {
    /// The file's name, as it was.
    var name: String
    var size: UInt64
    var sha256: String
    /// The drive it's on, by the name it had and, when known, the volume's own ID, which survives renaming the drive.
    var driveName: String
    var driveID: String?
    /// Where it is on that drive, from the drive's top.
    var drivePath: String
    var moved: Date
    /// Where its note is on the Mac, or would be: the file's own place, with `.hrmoved` on the end. It isn't written in the
    /// note: the note is wherever it's found.
    var notePath: String = ""
    /// The file's permissions as they were, which not every drive keeps: the file gets them again when it comes back. Nil
    /// for a file moved before they were kept.
    var mode: UInt16? = nil
    /// Its tags, where it came from and its quarantine, as macOS keeps them (`DriveMover.keptAttributes`), which go back on
    /// the file when it comes back. On record only: they aren't written in the note, and nothing of them goes on the drive.
    var attributes: [String: Data]? = nil

    static let ext = "hrmoved"
    static let firstLine = "Moved by Headroom. This file is on another drive."

    /// Where the file was, and where its note is.
    var originalPath: String { String(notePath.dropLast(Self.ext.count + 1)) }
    static func notePath(for original: String) -> String { original + "." + ext }
    static func isNote(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return name.hasSuffix("." + ext) && name.count > ext.count + 1
    }

    var isValidRecord: Bool {
        RelativePath.isValid(drivePath) && notePath.utf8.first == 47 && Self.isNote(notePath)
            && RelativePath.isValid(String(decoding: notePath.utf8.dropFirst(), as: UTF8.self)) && sha256.utf8.count == 64
            && sha256.allSatisfy(\.isHexDigit)
    }

    /// Where the file is when that drive is connected at this place.
    func pathOnDrive(mountedAt mount: String) -> String { (mount == "/" ? "" : mount) + "/" + drivePath }

    /// Which file on which drive this is: the same for a file's record and its note, wherever the note is found. The drive
    /// by its ID, or its name when it has none.
    struct FileKey: Hashable, Comparable {
        let drive: String
        let path: String

        static func < (lhs: Self, rhs: Self) -> Bool { (lhs.drive, lhs.path) < (rhs.drive, rhs.path) }
    }

    var fileKey: FileKey { FileKey(drive: driveID.map { "id:" + $0 } ?? "name:" + driveName, path: drivePath) }

    private static let dates: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// Keep ordinary notes readable by earlier builds. A leading space or newline in a file or drive
    /// name needs an escaped field, otherwise it can change a path or look like a new line of metadata.
    private static func line(_ key: String, _ value: String) -> String {
        if value != value.trimmingCharacters(in: .whitespaces) || value.contains(where: \.isNewline),
            let escaped = value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
        {
            return "\(key)-escaped: \(escaped)"
        }
        return "\(key): \(value)"
    }

    var text: String {
        var lines = [Self.firstLine, Self.line("name", name), "size: \(size)", "sha256: \(sha256)", Self.line("drive", driveName)]
        if let driveID { lines.append(Self.line("drive-id", driveID)) }
        lines += [Self.line("path", drivePath), "moved: \(Self.dates.string(from: moved))"]
        if let mode { lines.append("mode: " + String(mode, radix: 8)) }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Reads a note. Nil for anything that isn't one, or lacks what's needed to find the file again.
    static func parse(_ text: String, at notePath: String) -> MovedNote? {
        var fields: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            // The first of each: a value can't be replaced by a line further down.
            if key.hasSuffix("-escaped") {
                let raw = String(key.dropLast("-escaped".count))
                if fields[raw] == nil {
                    guard let decoded = value.removingPercentEncoding else { return nil }
                    fields[raw] = decoded
                }
            } else if fields[key] == nil {
                fields[key] = value
            }
        }
        guard let name = fields["name"], !name.isEmpty, let size = fields["size"].flatMap(UInt64.init), let hash = fields["sha256"]?.lowercased(),
            hash.count == 64, hash.allSatisfy(\.isHexDigit), let drive = fields["drive"], !drive.isEmpty, let path = fields["path"],
            RelativePath.isValid(path)
        else { return nil }
        let moved = fields["moved"].flatMap { dates.date(from: $0) } ?? Date(timeIntervalSince1970: 0)
        return MovedNote(
            name: name, size: size, sha256: hash, driveName: drive, driveID: fields["drive-id"].flatMap { $0.isEmpty ? nil : $0 },
            drivePath: path, moved: moved, notePath: notePath, mode: fields["mode"].flatMap { UInt16($0, radix: 8) }.map { $0 & 0o777 })
    }

    /// The note at this path, if there's a readable one. Notes are small: anything big isn't one.
    static func read(at path: String) -> MovedNote? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size < 64 << 10,
            let data = FileManager.default.contents(atPath: path)
        else { return nil }
        return parse(String(decoding: data, as: UTF8.self), at: path)
    }

    /// Whether this file's own note is where it would be: a note there for another file isn't it.
    var hasNote: Bool { Self.read(at: notePath)?.fileKey == fileKey }

    /// Takes this file's note away, when it's there: the file is back, or gone, and the note has nothing left to say.
    /// Anything else at that path is left alone.
    func removeNote() {
        guard Cleaner.mayAct(on: notePath), hasNote else { return }
        unlink(notePath)
    }

    /// Headroom's records brought up to date with the notes found on the disk. A record stays whether its note was found or
    /// not: a note that can't be read now, on a disk that's unplugged or in a folder that's locked, takes nothing out of
    /// Moved. A note found somewhere else, with none left where the record says, moved with its folder, and the record
    /// follows it. A note with no record, from another Mac or from before records were kept, gets one. Biggest first.
    static func reconciled(_ records: [MovedNote], with found: [MovedNote]) -> [MovedNote] {
        var notes: [FileKey: [MovedNote]] = [:]
        for note in found.sorted(by: { $0.notePath < $1.notePath }) { notes[note.fileKey, default: []].append(note) }
        var out: [MovedNote] = []
        var keys: Set<FileKey> = []
        // No record is ever moved to where another one is, and no note there gets a second record.
        var places = Set(records.map(\.notePath))
        for var record in records where keys.insert(record.fileKey).inserted {
            if let its = notes[record.fileKey], !its.contains(where: { $0.notePath == record.notePath }),
                let now = its.first(where: { !places.contains($0.notePath) })
            {
                record.notePath = now.notePath
                places.insert(now.notePath)
            }
            // A record written again by a version from before permissions were kept has lost them; its note still says.
            if record.mode == nil { record.mode = notes[record.fileKey]?.lazy.compactMap(\.mode).first }
            out.append(record)
        }
        for key in notes.keys.sorted() where !keys.contains(key) {
            guard let note = notes[key]?.first(where: { !places.contains($0.notePath) }) else { continue }
            places.insert(note.notePath)
            out.append(note)
        }
        return out.sorted { $0.size != $1.size ? $0.size > $1.size : $0.notePath < $1.notePath }
    }
}

/// What Headroom remembers of moved files between launches: a record of each, and whether a move leaves a note.
struct MovedState: Codable, Equatable {
    var files: [MovedNote] = []
    /// Nil until it's turned off or on: notes are left.
    var leavesNotes: Bool?
}

/// The file `MovedState` is kept in. It's one of its own, not part of `backup.json`: a version of Headroom from before
/// records were kept writes `backup.json` without what it doesn't know, and would take them all away.
enum MovedStore {
    static var url: URL { AppData.folder.appendingPathComponent("moved.json") }

    private static let records = makeStore(at: url)

    private static func makeStore(at url: URL) -> SavedJSON<MovedState> {
        SavedJSON(url) { $0.files.allSatisfy(\.isValidRecord) }
    }

    static func load(from file: URL = url) -> MovedState? {
        (file == url ? records : makeStore(at: file)).load()
    }

    @discardableResult
    static func save(_ state: MovedState, to file: URL = url) -> Bool {
        (file == url ? records : makeStore(at: file)).saveNow(state)
    }
}

/// The `name.sha256` Backup used to write beside each file on a drive. It isn't written any more: on a large exFAT drive each
/// took a whole 128 KB cluster, and the hash is kept on the Mac, in the note or Backup's record of copies. One from before
/// is still read.
enum Sidecar {
    static let ext = "sha256"

    static func path(for file: String) -> String { file + "." + ext }

    /// The hash in the `.sha256` beside a file, if one is there.
    static func hash(for file: String) -> String? {
        let sidecar = path(for: file)
        guard let version = FileVersion(regularFile: sidecar), version.size < 4096,
            let data = FileManager.default.contents(atPath: sidecar), data.count < 4096, version.stillMatches(sidecar),
            let first = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).first
        else { return nil }
        let hash = String(first.prefix(64)).lowercased()
        return hash.count == 64 && hash.allSatisfy(\.isHexDigit) ? hash : nil
    }
}
