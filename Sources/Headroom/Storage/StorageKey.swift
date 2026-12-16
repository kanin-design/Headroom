import CryptoKit
import Foundation

/// A file name for an exact drive identity. The fallback can be a mount path, where replacing punctuation
/// with underscores would give different drives the same cache.
enum StorageKey {
    static func forDrive(_ id: String) -> String {
        UUID(uuidString: id)?.uuidString ?? SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
