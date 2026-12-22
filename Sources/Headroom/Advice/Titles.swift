import Foundation

/// Reads what a file name says about what it is. Pure text, so it can be tested with made-up names.
enum Titles {
    /// Folders that hold many unrelated things, whatever's in them right now.
    static func isGeneralFolder(_ name: String) -> Bool {
        [
            "downloads", "torrents", "complete", "completed", "incomplete", "transmission", "seeding", "media", "movies", "films", "tv", "shows",
            "series", "video", "videos",
        ].contains(name.lowercased())
    }

    /// Whether a file's name ends in a frame number: `shot_00123.png`. A camera numbers its photos the same way, and those
    /// are nothing like frames, so its names don't count.
    static func isNumberedFrame(_ fileName: String) -> Bool {
        let upper = fileName.uppercased()
        for camera in ["IMG", "DSC", "DSCF", "DSCN", "PXL", "GOPR", "GX0", "MVI", "SAM", "P10", "_DSC", "_MG", "PHOTO", "SCREENSHOT", "SCREEN SHOT"]
        where upper.hasPrefix(camera) { return false }
        let stem = (fileName as NSString).deletingPathExtension
        var digits = 0
        for ch in stem.reversed() {
            if ch.isNumber { digits += 1 } else { break }
        }
        return digits >= 2
    }

    /// An app's name without the ending the Finder hides. Only at the end: "Notes.app Helper" keeps all of its name.
    static func withoutAppEnding(_ name: String) -> String {
        name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    /// How a number of months reads, for "no sign of use".
    static func monthsText(since date: Date, now: Date = Date()) -> String {
        let days = Int(now.timeIntervalSince(date) / 86_400)
        if days < 14 { return UIText.Catalog.Advisors.days(days) }
        if days < 60 { return UIText.Catalog.Advisors.weeks(days / 7) }
        if days < 730 { return UIText.Catalog.Advisors.months(days / 30) }
        return UIText.Catalog.Advisors.years(days / 365)
    }

    /// Headroom is written in English, so its dates are too: with the clock and the order of the days of where you are,
    /// never with another language's words in the middle of an English sentence.
    static let locale = Locale(identifier: "en_" + (Locale.current.region?.identifier ?? "US"))

    private static func dayFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }

    private static let thisYear = dayFormatter("MMM d"), anotherYear = dayFormatter("MMM yyyy")

    static func dayText(_ date: Date, now: Date = Date()) -> String {
        let sameYear = Calendar.current.isDate(date, equalTo: now, toGranularity: .year)
        return (sameYear ? thisYear : anotherYear).string(from: date)
    }

}

/// The text format Transmission keeps its records in.
enum Bencode {
    indirect enum Value {
        case int(Int)
        case bytes(Data)
        case list([Value])
        case dict([String: Value])

        var int: Int? { if case .int(let v) = self { return v } else { return nil } }
        var string: String? { if case .bytes(let d) = self { return String(data: d, encoding: .utf8) } else { return nil } }
        var dict: [String: Value]? { if case .dict(let d) = self { return d } else { return nil } }
    }

    static func parse(_ data: Data) -> Value? {
        let bytes = [UInt8](data)
        var at = 0
        return value(bytes, &at, depth: 0)
    }

    private static func value(_ b: [UInt8], _ at: inout Int, depth: Int) -> Value? {
        guard at < b.count, depth < 32 else { return nil }
        switch b[at] {
        case 0x69:  // i123e
            at += 1
            var end = at
            while end < b.count, b[end] != 0x65 { end += 1 }
            guard end < b.count, let v = Int(String(decoding: b[at..<end], as: UTF8.self)) else { return nil }
            at = end + 1
            return .int(v)
        case 0x6C:  // list
            at += 1
            var out: [Value] = []
            while at < b.count, b[at] != 0x65 {
                guard let v = value(b, &at, depth: depth + 1) else { return nil }
                out.append(v)
            }
            at += 1
            return .list(out)
        case 0x64:  // dict
            at += 1
            var out: [String: Value] = [:]
            while at < b.count, b[at] != 0x65 {
                guard case .bytes(let key)? = value(b, &at, depth: depth + 1), let v = value(b, &at, depth: depth + 1) else { return nil }
                out[String(decoding: key, as: UTF8.self)] = v
            }
            at += 1
            return .dict(out)
        default:  // 4:name
            var end = at
            while end < b.count, b[end] != 0x3A { end += 1 }
            guard end < b.count, let count = Int(String(decoding: b[at..<end], as: UTF8.self)), count >= 0, count <= b.count - end - 1 else {
                return nil
            }
            let start = end + 1
            at = start + count
            return .bytes(Data(b[start..<at]))
        }
    }
}

/// Steam's text format: `"key"   "value"` on each line.
enum SteamText {
    static func values(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\"", omittingEmptySubsequences: false)
            if parts.count >= 5, out[String(parts[1])] == nil { out[String(parts[1])] = String(parts[3]) }
        }
        return out
    }
}
