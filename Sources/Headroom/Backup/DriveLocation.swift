import Foundation

extension DriveInfo {
    /// The folders for a new backup might not exist yet. Check the closest existing directory
    /// before creating anything, including a first backup on a freshly connected drive.
    func canCreateFile(at path: String) -> Bool {
        guard let absolute = BackupPaths.fromDriveTop(path, mount: "/"), !absolute.isEmpty, path != mountPath else { return false }
        var parent = RelativePath.parent(of: path)
        if parent.isEmpty { parent = "/" }
        var info = stat()
        while lstat(parent, &info) != 0 {
            guard errno == ENOENT, parent != mountPath, parent != "/" else { return false }
            parent = RelativePath.parent(of: parent)
            if parent.isEmpty { parent = "/" }
        }
        return info.st_mode & S_IFMT == S_IFDIR && containsMountedFile(parent)
    }

    /// Missing folders count as empty only if their nearest existing parent is still on the selected drive.
    func containsListingFolder(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return errno == ENOENT && canCreateFile(at: path) }
        return info.st_mode & S_IFMT == S_IFDIR && containsMountedFile(path)
    }

    /// A drive can be unplugged and its mount point reused while a confirmation is open.
    func containsMountedFile(_ path: String) -> Bool {
        guard BackupPaths.fromDriveTop(path, mount: "/") != nil, let real = PathMath.resolved(path) else { return false }
        // Foundation and statfs may spell the same mount differently, for example /tmp and /private/tmp.
        // Resolve both ends before checking containment. Never accept a redirect outside this volume.
        let mount = BackupPaths.folder(real, onDriveAt: mountPath) != nil ? mountPath : PathMath.resolved(mountPath)
        guard let mount, BackupPaths.folder(real, onDriveAt: mount) != nil else { return false }
        if let uuid { return Cleaner.diskID(of: real) == uuid }
        var disk = statfs()
        return statfs(real, &disk) == 0 && disk.mountedOn == mount
    }
}
