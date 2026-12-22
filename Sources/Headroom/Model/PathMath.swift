import Foundation

/// Paths compare as text, and a folder covers what's inside it.
enum PathMath {
    @inline(__always) static func isInside(_ path: String, _ folder: String) -> Bool {
        path == folder || path.hasPrefix(folder + "/")
    }

    /// The folders a path is in, the nearest first: /a/b and /a for /a/b/c.
    static func folders(around path: String) -> some Sequence<String> {
        sequence(state: path[...]) { rest -> String? in
            guard let slash = rest.utf8.lastIndex(of: 0x2F), slash != rest.startIndex else { return nil }
            rest = rest[..<slash]
            return String(rest)
        }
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

    /// For comparing the way a Mac disk does: `.SSH` and `.ssh` are one folder to it.
    static func folded(_ path: String) -> String {
        path.utf8.allSatisfy { $0 < 0x80 } ? path.lowercased() : path.folding(options: .caseInsensitive, locale: nil)
    }

    /// The last name in a path as the disk spells it: `Dev` where the folder is called `dev`. As written when nothing is
    /// there, or when the disk answers with another name, as it can for a file with several hardlinks.
    static func nameOnDisk(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        var wanted = attrlist()
        wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        wanted.commonattr = attrgroup_t(ATTR_CMN_NAME)
        var answer = [UInt8](repeating: 0, count: 1100)
        guard getattrlist(path, &wanted, &answer, answer.count, UInt32(FSOPT_NOFOLLOW)) == 0 else { return name }
        let found = answer.withUnsafeBytes { raw -> String? in
            // The answer's length, then where the name starts, counted from here.
            let at = 4 + Int(raw.loadUnaligned(fromByteOffset: 4, as: attrreference_t.self).attr_dataoffset)
            guard at > 0, at < raw.count else { return nil }
            return String(decoding: raw[at...].prefix { $0 != 0 }, as: UTF8.self)
        }
        guard let found, folded(found) == folded(name) else { return name }
        return found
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
