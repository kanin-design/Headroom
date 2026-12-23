import Foundation

/// A selection can outlive the files it describes. Verify the current copies just before moving anything to Trash.
/// Reading a saved hash alone can't establish that a drive file is still the one that was backed up.
enum DriveRemoval {
    private typealias Failure = DriveMover.Failure
    private typealias Text = UIText.Inspector.Backup

    @discardableResult
    static func check(_ file: DriveFile, expected: String?, stop: LockedFlag, progress: @escaping (UInt64) -> Void) throws -> String? {
        guard !stop.value else { throw Failure.stopped }
        guard Cleaner.mayAct(on: file.path) else { throw Failure.notAllowed }
        guard let drive = FileVersion(regularFile: file.path) else { throw Failure.io(Text.notOnDrive(file.driveName)) }
        guard drive.size == file.bytes else { throw Failure.io(Text.changedOnTheDrive) }
        switch file.place {
        case .both, .onlyDrive, .differs: break
        case .moved:
            guard expected != nil else { throw Failure.io(Text.couldntReadIt) }
        case .onlyMac, .leftOut, .missing: throw Failure.notAllowed
        }

        // A confirmed drive-only file may have no record to check against.
        guard file.place == .both || expected != nil else { return nil }
        let source = SourceName(of: file.macPath)
        let mac = file.place == .both ? FileVersion(regularFile: file.macPath) : nil
        if file.place == .both {
            guard let mac else { throw Failure.io(Text.notOnAnyMore(source.inText)) }
            guard !mac.isSameFile(as: drive), mac.size == drive.size else { throw Failure.io(Text.sourceCopyChanged(source.title)) }
        }
        let found = try DriveMover.hash(file.path, stop: stop) { progress(mac == nil ? $0 : $0 / 2) }
        if let expected, found.hash != expected { throw Failure.io(Text.changedOnTheDrive) }
        if let mac {
            let local = try DriveMover.hash(file.macPath, stop: stop) { progress((file.bytes + $0) / 2) }
            guard found.hash == local.hash else { throw Failure.io(Text.sourceCopyDiffers(source.title)) }
            guard mac.stillMatches(file.macPath) else { throw Failure.io(Text.sourceCopyChanged(source.title)) }
        }
        guard !stop.value else { throw Failure.stopped }
        guard drive.stillMatches(file.path) else { throw Failure.io(Text.changedOnTheDrive) }
        return found.hash
    }

    static func trash(_ file: DriveFile, on drive: DriveInfo, expected: String?, stop: LockedFlag, progress: @escaping (UInt64) -> Void) throws {
        guard drive.containsMountedFile(file.path) else { throw Failure.driveMissing(drive.name) }
        let beside = Sidecar.path(for: file.path)
        let prior = FileVersion(regularFile: beside)
        let checksum = prior == nil ? nil : Sidecar.hash(for: file.path)
        let verified = try check(file, expected: expected ?? checksum, stop: stop, progress: progress)
        guard !stop.value else { throw Failure.stopped }
        _ = try Cleaner.trash(file.path)
        // Never remove an arbitrary sibling just because its name ends in .sha256.
        if let verified, checksum == verified, let prior, prior.stillMatches(beside) {
            _ = try? Cleaner.trash(beside)
        }
    }
}
