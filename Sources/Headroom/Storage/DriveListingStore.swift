import Foundation
import OSLog
import SQLite3

/// One index per drive. A subfolder read or refresh touches just its own path range, even on a very large drive.
/// Each operation opens its own connection, so independent drives never wait on a shared application lock.
struct DriveListingStore {
    struct Snapshot {
        let files: [String: DriveListing.File]
        let readAt: Date
    }

    private let database: URL
    private let legacy: URL?
    private static let log = Logger(subsystem: "Headroom", category: "Drive listings")

    init(drive: String, directory: URL) {
        // Legacy names erased punctuation, so an old mount path cannot distinguish e.g. My_Drive and My Drive.
        // Only migrate an unambiguous identity. Keep the original file in either case.
        let exact = !drive.isEmpty && drive.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        legacy = exact ? directory.appendingPathComponent(drive + ".json") : nil
        let key = StorageKey.forDrive(drive)
        database = directory.appendingPathComponent(key + ".sqlite")
    }

    func snapshot(under folder: String) -> Snapshot? {
        guard RelativePath.isValid(folder, allowRoot: true) else { return nil }
        let fm = FileManager.default
        guard fm.fileExists(atPath: database.path) || hasLegacy else { return nil }
        do {
            let db = try open()
            return try db.transaction(writing: false) {
                guard let date = try db.readAt(folder) else { return nil }
                return Snapshot(files: try db.files(under: folder), readAt: date)
            }
        } catch {
            Self.log.error("Could not read the drive listing: \(error.localizedDescription)")
            // A pre-migration cache can still be read from a full volume or beside a damaged database.
            // A known newer schema takes precedence. Never reintroduce an old subtree on a transient lock error.
            if fm.fileExists(atPath: database.path), !ListingConnection.isCorrupt(error) {
                guard (try? ListingConnection(database).version()) == 0 else { return nil }
            }
            guard let old = try? legacyListing(), let date = old.readAt(folder) else { return nil }
            return Snapshot(files: old.files(under: folder), readAt: date)
        }
    }

    func record(_ files: [String: DriveListing.File], under folder: String, at date: Date) throws {
        guard RelativePath.isValid(folder, allowRoot: true), date.timeIntervalSinceReferenceDate.isFinite else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try FileManager.default.createDirectory(at: database.deletingLastPathComponent(), withIntermediateDirectories: true)
        let db = try openForRecord()
        try db.transaction(writing: true) {
            try db.removeSubtree(folder)
            try db.insert(files, under: folder)
            try db.observe(folder, at: date)
        }
    }

    private var hasLegacy: Bool {
        guard let legacy else { return false }
        return FileVersion(regularFile: legacy.path) != nil
    }

    private func legacyListing() throws -> DriveListing {
        guard let legacy, hasLegacy else { throw CocoaError(.fileNoSuchFile) }
        let old = try JSONDecoder().decode(DriveListing.self, from: Data(contentsOf: legacy))
        guard old.files.keys.allSatisfy({ RelativePath.isValid($0) }),
            old.folders.keys.allSatisfy({ RelativePath.isValid($0, allowRoot: true) })
        else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid relative path in drive listing"))
        }
        return old
    }

    /// Rebuild only on a new observation from the drive. Keep the damaged file, and never rename
    /// a busy database, a newer schema, a symlink or a database with an outstanding journal.
    private func openForRecord() throws -> ListingConnection {
        let version = FileVersion(regularFile: database.path)
        do {
            return try open(rebuilding: true)
        } catch {
            let fm = FileManager.default
            guard ListingConnection.isCorrupt(error), let version, version.stillMatches(database.path),
                !["-journal", "-wal", "-shm"].contains(where: { fm.fileExists(atPath: database.path + $0) })
            else { throw error }
            let aside = database.deletingPathExtension().appendingPathExtension("unreadable-" + UUID().uuidString + ".sqlite")
            try fm.moveItem(at: database, to: aside)
            Self.log.error("Kept the damaged drive listing in \(aside.lastPathComponent)")
            return try open(rebuilding: true)
        }
    }

    private func open(rebuilding: Bool = false) throws -> ListingConnection {
        let db = try ListingConnection(database)
        switch try db.version() {
        case 1: return db
        case 0:
            // Creation and import commit together. A stopped import can be retried without duplicating a row.
            try db.transaction(writing: true) {
                if try db.version() == 1 { return }
                try db.execute(
                    """
                    CREATE TABLE files (
                        path TEXT PRIMARY KEY, spelling TEXT, size INTEGER NOT NULL, allocated INTEGER NOT NULL, modified INTEGER NOT NULL
                    ) WITHOUT ROWID;
                    CREATE TABLE folders (path TEXT PRIMARY KEY, observed REAL NOT NULL) WITHOUT ROWID;
                    """)
                if hasLegacy {
                    do {
                        let old = try legacyListing()
                        try db.insert(old.files, under: "")
                        for (folder, date) in old.folders { try db.observe(folder, at: date) }
                    } catch is DecodingError where rebuilding {
                        // Reading alone leaves an interrupted migration retryable. An online scan can
                        // start a fresh cache in place of an unreadable legacy file. Keep the original.
                        Self.log.error("The previous drive listing could not be decoded")
                    }
                }
                try db.execute("PRAGMA user_version = 1")
            }
            return db
        default: throw CocoaError(.fileReadUnsupportedScheme)
        }
    }
}

private final class ListingConnection {
    private static let domain = "Headroom.DriveListing"

    static func isCorrupt(_ error: Error) -> Bool {
        let failure = error as NSError
        return failure.domain == domain && (failure.code == Int(SQLITE_CORRUPT) || failure.code == Int(SQLITE_NOTADB))
    }

    private let db: OpaquePointer
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(_ url: URL) throws {
        var handle: OpaquePointer?
        // SQLite's NOFOLLOW applies to parent components too. macOS uses aliases for /var and /tmp.
        // Canonicalize only the parent, leaving SQLite to refuse a symlink in place of the database.
        guard let parent = PathMath.resolved(url.deletingLastPathComponent().path) else { throw CocoaError(.fileNoSuchFile) }
        let path = parent + "/" + url.lastPathComponent
        let code = sqlite3_open_v2(path, &handle, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW, nil)
        guard code == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw CocoaError(.fileReadUnknown)
        }
        db = handle
        sqlite3_busy_timeout(db, 2500)
    }

    deinit { sqlite3_close(db) }

    private func check(_ code: Int32, expecting expected: Int32 = SQLITE_OK) throws {
        if code != expected {
            throw NSError(
                domain: Self.domain, code: Int(code), userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    func execute(_ sql: String) throws {
        try check(sqlite3_exec(db, sql, nil, nil, nil))
    }

    func transaction<T>(writing: Bool, _ operation: () throws -> T) throws -> T {
        try execute(writing ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            let answer = try operation()
            try execute("COMMIT")
            return answer
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func query<T>(_ sql: String, _ operation: (OpaquePointer) throws -> T) throws -> T {
        var statement: OpaquePointer?
        try check(sqlite3_prepare_v2(db, sql, -1, &statement, nil))
        guard let statement else { throw CocoaError(.fileReadCorruptFile) }
        defer { sqlite3_finalize(statement) }
        return try operation(statement)
    }

    private func bind(_ value: String, at index: Int32, to statement: OpaquePointer) throws {
        try check(sqlite3_bind_text(statement, index, value, -1, transient))
    }

    func version() throws -> Int32 {
        try query("PRAGMA user_version") { row in
            try check(sqlite3_step(row), expecting: SQLITE_ROW)
            return sqlite3_column_int(row, 0)
        }
    }

    /// Match a path component boundary with the binary index. "/" is immediately followed by "0" in UTF-8.
    /// This avoids LIKE's case folding and wildcard semantics for names containing '%' or '_'.
    private func range<T>(_ sql: String, under folder: String, _ operation: (OpaquePointer) throws -> T) throws -> T {
        let path = folder.precomposedStringWithCanonicalMapping
        return try query(sql + (path.isEmpty ? "" : " WHERE path >= ? AND path < ?")) { row in
            if !path.isEmpty {
                try bind(path + "/", at: 1, to: row)
                try bind(path + "0", at: 2, to: row)
            }
            return try operation(row)
        }
    }

    func removeSubtree(_ folder: String) throws {
        // A file can be replaced by a directory between two observations. A range starting at "path/"
        // would otherwise leave the old file at "path" (or at a parent) alongside the new children.
        if !folder.isEmpty {
            try query("DELETE FROM files WHERE path = ?") { row in
                var path = folder.precomposedStringWithCanonicalMapping
                while !path.isEmpty {
                    try bind(path, at: 1, to: row)
                    try check(sqlite3_step(row), expecting: SQLITE_DONE)
                    try check(sqlite3_reset(row))
                    path = RelativePath.parent(of: path)
                }
            }
        }
        for sql in ["DELETE FROM files", "DELETE FROM folders"] {
            try range(sql, under: folder) { try check(sqlite3_step($0), expecting: SQLITE_DONE) }
        }
    }

    func insert(_ files: [String: DriveListing.File], under folder: String) throws {
        let prefix = folder.isEmpty ? "" : folder + "/"
        try query("INSERT INTO files (path, spelling, size, allocated, modified) VALUES (?, ?, ?, ?, ?)") { row in
            for (relative, info) in files {
                guard RelativePath.isValid(relative) else { throw CocoaError(.fileWriteInvalidFileName) }
                let raw = prefix.isEmpty ? relative : prefix + relative
                // Match like Swift's String dictionary, but return the original spelling for file system paths.
                let key = raw.utf8.allSatisfy({ $0 < 128 }) ? raw : raw.precomposedStringWithCanonicalMapping
                try bind(key, at: 1, to: row)
                if key.utf8.elementsEqual(raw.utf8) {
                    try check(sqlite3_bind_null(row, 2))
                } else {
                    try bind(raw, at: 2, to: row)
                }
                try check(sqlite3_bind_int64(row, 3, Int64(bitPattern: info.size)))
                try check(sqlite3_bind_int64(row, 4, Int64(bitPattern: info.allocated)))
                try check(sqlite3_bind_int64(row, 5, Int64(info.modified)))
                try check(sqlite3_step(row), expecting: SQLITE_DONE)
                try check(sqlite3_reset(row))
            }
        }
    }

    func observe(_ folder: String, at date: Date) throws {
        try query("INSERT OR REPLACE INTO folders VALUES (?, ?)") { row in
            try bind(folder.precomposedStringWithCanonicalMapping, at: 1, to: row)
            try check(sqlite3_bind_double(row, 2, date.timeIntervalSinceReferenceDate))
            try check(sqlite3_step(row), expecting: SQLITE_DONE)
        }
    }

    func readAt(_ folder: String) throws -> Date? {
        try query("SELECT observed FROM folders WHERE path = ?") { row in
            var path = folder.precomposedStringWithCanonicalMapping
            while true {
                try bind(path, at: 1, to: row)
                let next = sqlite3_step(row)
                if next == SQLITE_ROW {
                    let observed = sqlite3_column_double(row, 0)
                    guard observed.isFinite, sqlite3_column_type(row, 0) == SQLITE_FLOAT else { throw CocoaError(.fileReadCorruptFile) }
                    return Date(timeIntervalSinceReferenceDate: observed)
                }
                try check(next, expecting: SQLITE_DONE)
                if path.isEmpty { return nil }
                path = RelativePath.parent(of: path)
                try check(sqlite3_reset(row))
            }
        }
    }

    private func text(_ row: OpaquePointer, column: Int32) throws -> String {
        guard sqlite3_column_type(row, column) == SQLITE_TEXT, let raw = sqlite3_column_text(row, column) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let bytes = UnsafeBufferPointer(start: raw, count: Int(sqlite3_column_bytes(row, column)))
        guard let value = String(validating: bytes, as: UTF8.self) else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }

    func files(under folder: String) throws -> [String: DriveListing.File] {
        let depth = RelativePath.components(in: folder)
        return try range("SELECT path, spelling, size, allocated, modified FROM files", under: folder) { row in
            var files: [String: DriveListing.File] = [:]
            while true {
                let next = sqlite3_step(row)
                if next == SQLITE_DONE { return files }
                try check(next, expecting: SQLITE_ROW)
                // SQLite can coerce a damaged text value into a plausible zero. Require the stored types,
                // and only accept an alternate spelling of the indexed path itself.
                let key = try text(row, column: 0)
                let path = sqlite3_column_type(row, 1) == SQLITE_NULL ? key : try text(row, column: 1)
                guard path == key, let relative = RelativePath.dropping(depth, from: path), RelativePath.isValid(relative),
                    sqlite3_column_type(row, 2) == SQLITE_INTEGER, sqlite3_column_type(row, 3) == SQLITE_INTEGER,
                    sqlite3_column_type(row, 4) == SQLITE_INTEGER, let modified = UInt32(exactly: sqlite3_column_int64(row, 4))
                else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                files[relative] = DriveListing.File(
                    size: UInt64(bitPattern: sqlite3_column_int64(row, 2)), allocated: UInt64(bitPattern: sqlite3_column_int64(row, 3)),
                    modified: modified)
            }
        }
    }
}
