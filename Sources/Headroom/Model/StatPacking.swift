import Darwin

/// Deduplicate rows inside the scan's own table, with row zero reserved for all-zero records.
/// Only the scanner owns this table. Its live pictures have independent copies of their statistics.
enum StatPacking {
    static func pack(_ rows: UnsafeMutablePointer<UInt32>, nodes n: Int, width: Int) -> (index: UnsafeMutablePointer<UInt32>, rowCount: UInt32) {
        let index = vmAlloc(UInt32.self, n)
        var slots = 1024
        while slots < 2 * n { slots <<= 1 }
        let seen = vmAlloc(UInt32.self, slots)
        defer { vmFree(seen, slots) }
        var next: UInt32 = 1
        let bytes = width * MemoryLayout<UInt32>.stride
        // Process the root last, leaving slot zero untouched. When reading node i > 0, at most
        // i - 1 distinct rows have been kept, so the next write can never overwrite unread data.
        for sequence in 1...n {
            let i = sequence == n ? 0 : sequence
            let row = UnsafeRawPointer(rows + i * width)
            var hash: UInt64 = 0
            var anything: UInt64 = 0
            for word in 0..<(bytes / 8) {
                let value = row.loadUnaligned(fromByteOffset: word * 8, as: UInt64.self)
                anything |= value
                hash = (hash ^ value) &* 0x9E37_79B9_7F4A_7C15
                hash ^= hash >> 29
            }
            if !width.isMultiple(of: 2) {
                let last = UInt64(row.loadUnaligned(fromByteOffset: bytes - 4, as: UInt32.self))
                anything |= last
                hash ^= last &* 0x9E37_79B9_7F4A_7C15
            }
            guard anything != 0 else { continue }
            var at = Int(truncatingIfNeeded: hash) & (slots - 1)
            while true {
                let candidate = seen[at]
                if candidate == 0 {
                    if Int(next) != i { (rows + Int(next) * width).update(from: rows + i * width, count: width) }
                    seen[at] = next
                    index[i] = next
                    next += 1
                    break
                }
                if memcmp(rows + Int(candidate) * width, row, bytes) == 0 {
                    index[i] = candidate
                    break
                }
                at = (at + 1) & (slots - 1)
            }
        }
        rows.update(repeating: 0, count: width)
        return (index, next)
    }
}
