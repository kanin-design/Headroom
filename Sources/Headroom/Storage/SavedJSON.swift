import Foundation
import OSLog

/// Saves own their input values. The main actor can keep editing a plan while its previous value is encoded.
/// A normal quit waits for the last queued value, including a quit delayed by a clean or an update.
enum Saves {
    fileprivate static let queue = DispatchQueue(label: "Headroom.saves", qos: .utility)
    fileprivate static let log = Logger(subsystem: "Headroom", category: "Storage")

    static func flush() {
        queue.sync {}
    }

    /// One per document. While a write is running, keep only its latest successor. In particular,
    /// a fast series of map changes must not retain a whole colour dictionary for every frame.
    final class Latest: @unchecked Sendable {
        private let lock = NSLock()
        private var pending: (@Sendable () -> Void)?

        fileprivate func submit(_ write: @escaping @Sendable () -> Void) {
            lock.withLock {
                let schedule = pending == nil
                pending = write
                if schedule { queue.async { self.runNext() } }
            }
        }

        private func runNext() {
            let next = lock.withLock {
                defer { pending = nil }
                return pending
            }
            next?()
        }

        func writeCache<T: Encodable & Sendable>(_ value: T, to file: URL) {
            submit {
                do {
                    try JSONEncoder().encode(value).write(to: file, options: .atomic)
                } catch {
                    log.error("Could not save \(file.lastPathComponent): \(error.localizedDescription)")
                }
            }
        }
    }
}

/// User records, as the same Codable JSON that earlier builds wrote. Only the save queue accesses the file and stamp.
/// A failed read must never turn into an empty document that silently replaces the original at quit.
final class SavedJSON<Value: Codable & Equatable & Sendable>: @unchecked Sendable {
    private let url: URL
    private let accepts: @Sendable (Value) -> Bool
    private var saved: FileVersion?
    /// What this window last read or wrote there. The stamp only says that something touched the file: a tag, a backup tool
    /// or another copy of Headroom saving the same list changes it too, and none of those is a conflict.
    private var savedData: Data?
    private var hasSnapshot = false
    private var conflict: URL?

    typealias FailureHandler = @MainActor @Sendable (String) -> Void
    private let writes = Saves.Latest()

    init(_ url: URL, accepts: @escaping @Sendable (Value) -> Bool = { _ in true }) {
        self.url = url
        self.accepts = accepts
    }

    func load() -> Value? {
        Saves.queue.sync {
            do {
                let snapshot = try read()
                saved = snapshot.version
                savedData = snapshot.data
                conflict = nil
                hasSnapshot = true
                return snapshot.value
            } catch {
                // If the read failed, a later successful open must not give this window permission
                // to replace records that it never loaded.
                saved = nil
                savedData = nil
                hasSnapshot = true
                Saves.log.error("Could not load \(self.url.lastPathComponent): \(error.localizedDescription)")
                return nil
            }
        }
    }

    func save(_ value: Value, onFailure: FailureHandler? = nil) {
        writes.submit { [self] in
            guard !write(value, durable: false), let onFailure else { return }
            let name = url.lastPathComponent
            DispatchQueue.main.async { onFailure(name) }
        }
    }

    /// A move must wait for its recovery record and check success before it touches the original.
    @discardableResult
    func saveNow(_ value: Value) -> Bool {
        Saves.queue.sync { write(value, durable: true) }
    }

    private func stamp() throws -> FileVersion? {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw POSIXError(.EINVAL) }
        return FileVersion(info)
    }

    private func read(locked: Bool = false) throws -> (value: Value?, version: FileVersion?, data: Data?) {
        guard let stamp = try stamp() else { return (nil, nil, nil) }
        let data = try Data(contentsOf: url)
        if let value = try? JSONDecoder().decode(Value.self, from: data), accepts(value) {
            return (value, stamp, data)
        }
        // Keep each distinct unreadable file, even after a second failure. A failed rename leaves it in place
        // and aborts the write. An I/O failure above leaves it alone too.
        let lock = locked ? nil : try lockDirectory()
        defer { if let lock { close(lock) } }
        let parent = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent + "-unreadable"
        var aside = parent.appendingPathComponent(stem + ".json")
        if FileManager.default.fileExists(atPath: aside.path) {
            aside = parent.appendingPathComponent(stem + "-" + UUID().uuidString + ".json")
        }
        guard stamp.stillMatches(url.path) else { throw POSIXError(.EBUSY) }
        try FileManager.default.moveItem(at: url, to: aside)
        Saves.log.error("Saved unreadable records in \(aside.lastPathComponent)")
        return (nil, nil, nil)
    }

    /// Two Headroom processes can each hold a different list. Lock the stable parent
    /// directory across the version check and rename. The JSON file itself changes inode on each save.
    private func lockDirectory() throws -> Int32 {
        let fd = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let code = POSIXErrorCode(rawValue: errno) ?? .EIO
            close(fd)
            throw POSIXError(code)
        }
        return fd
    }

    /// A window can lose a race either during the other writer's rename or afterwards. Its private
    /// recovery file is safe to update in both cases, even when the main file is locked.
    private func keepConflict(_ data: Data) throws {
        let stem = url.deletingPathExtension().lastPathComponent
        let file = conflict ?? url.deletingLastPathComponent().appendingPathComponent(stem + "-conflict-" + UUID().uuidString + ".json")
        try data.write(to: file, options: .atomic)
        conflict = file
        Saves.log.error("Kept concurrent changes in \(file.lastPathComponent)")
    }

    /// Whether the file still says what this window last read or wrote. The same list can be written with its keys in
    /// another order.
    private func isWhatWasSaved(_ value: Value, _ data: Data?) -> Bool {
        guard let savedData else { return false }
        return data == savedData || (try? JSONDecoder().decode(Value.self, from: savedData)) == value
    }

    private func write(_ value: Value, durable: Bool) -> Bool {
        do {
            guard accepts(value) else { throw POSIXError(.EINVAL) }
            let data = try JSONEncoder().encode(value)
            // Check on first write, or if another process replaced the file. Never decode it on every tick.
            let lock: Int32
            do {
                lock = try lockDirectory()
            } catch let error as POSIXError where !durable && error.code.rawValue == EWOULDBLOCK {
                try keepConflict(data)
                throw error
            }
            defer { close(lock) }
            let current = try stamp()
            if current != saved {
                let replacement = try read(locked: true)
                // A corrupt replacement was set aside. A valid change or removal belongs to another
                // writer. Reject stale moves. Keep this window's latest plan or selection in its own
                // recovery file, without repeatedly creating new conflicts on every click.
                if hasSnapshot, current == nil || replacement.value.map({ $0 != value && !isWhatWasSaved($0, replacement.data) }) == true {
                    if !durable { try keepConflict(data) }
                    throw POSIXError(.EBUSY)
                }
            }
            if durable {
                // A full disk can fail on sync. Keep the last good record under its name until this one is complete.
                let temporary = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".tmp")
                try data.write(to: temporary, options: .withoutOverwriting)
                defer { try? FileManager.default.removeItem(at: temporary) }
                try FileSync.flush(temporary.path)
                guard rename(temporary.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                try FileSync.afterRename(url.path)
            } else {
                try data.write(to: url, options: .atomic)
            }
            saved = try stamp()
            savedData = data
            hasSnapshot = true
            return saved != nil
        } catch {
            Saves.log.error("Could not save \(self.url.lastPathComponent): \(error.localizedDescription)")
            return false
        }
    }
}
