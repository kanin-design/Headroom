import Foundation

/// Paths compare as text, and a folder covers what's inside it.
enum PathMath {
    @inline(__always) static func isInside(_ path: String, _ folder: String) -> Bool {
        path == folder || path.hasPrefix(folder + "/")
    }

    /// Where the startup disk really keeps everything that isn't macOS itself. The map knows its folders by their place
    /// here. Everything else (the plan, other apps, what's shown) writes them without it.
    static let dataVolume = "/System/Volumes/Data"

    /// The path as you'd write it, without the data volume's prefix that macOS keeps out of sight.
    static func visible(_ path: String) -> String {
        path.hasPrefix(dataVolume + "/") ? String(path.dropFirst(dataVolume.count)) : path
    }

    /// The path as the system spells it, every link followed: /tmp/x is /private/tmp/x. As it is when it isn't there.
    static func canonical(_ path: String) -> String { resolved(path) ?? path }

    /// A file that cannot be resolved must never be treated as a confirmed backup destination.
    static func resolved(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(validatingCString: real)
    }

    /// The top of the disk a path is on.
    static func mount(of path: String) -> String {
        guard path.hasPrefix("/Volumes/") else { return "/" }
        let parts = path.split(separator: "/", maxSplits: 2)
        return parts.count >= 2 ? "/\(parts[0])/\(parts[1])" : "/"
    }

    /// Nothing at this path any more, on a disk that's plugged in. A place that can't be read without Full Disk Access
    /// isn't gone.
    static func isGone(_ path: String) -> Bool {
        let top = mount(of: path)
        guard top == "/" || FileManager.default.fileExists(atPath: top) else { return false }
        var info = stat()
        guard lstat(path, &info) != 0 else { return false }
        return errno == ENOENT || errno == ENOTDIR
    }
}
