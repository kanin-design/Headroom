import Foundation

/// A path within a drive. POSIX separates components at the byte 0x2F, even immediately before a
/// combining mark, where Swift's Character boundaries may differ.
enum RelativePath {
    static func isValid(_ path: String, allowRoot: Bool = false) -> Bool {
        if path.isEmpty { return allowRoot }
        var length = 0
        var dotsOnly = true
        for byte in path.utf8 {
            if byte == 0 { return false }
            if byte == 47 {
                if length == 0 || (dotsOnly && length <= 2) { return false }
                length = 0
                dotsOnly = true
            } else {
                length += 1
                if byte != 46 { dotsOnly = false }
            }
        }
        return length > 0 && (!dotsOnly || length > 2)
    }

    static func parent(of path: String) -> String {
        guard let slash = path.utf8.lastIndex(of: 47) else { return "" }
        return String(decoding: path.utf8[..<slash], as: UTF8.self)
    }

    static func components(in folder: String) -> Int {
        folder.isEmpty ? 0 : 1 + folder.utf8.count(where: { $0 == 47 })
    }

    /// The stored folder may use another canonically equivalent spelling with a different byte length.
    static func dropping(_ count: Int, from path: String) -> String? {
        if count == 0 { return path }
        var bytes = path.utf8[...]
        for _ in 0..<count {
            guard let slash = bytes.firstIndex(of: 47) else { return nil }
            bytes = bytes[bytes.index(after: slash)...]
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
