/// The thing at each path, by the path's number, once the picture is made and nothing more is added: the numbers in
/// order with their things beside them, 12 bytes each, found by halving. The dictionary they're gathered in, made with
/// room to spare for every thing on the map, took twice that for as long as the picture was kept.
struct KeyTable: Sendable {
    private let keys: [UInt64]
    private let nodes: [UInt32]

    init(_ byKey: [UInt64: UInt32]) {
        let sorted = byKey.keys.sorted()
        keys = sorted
        nodes = sorted.map { byKey[$0] ?? 0 }
    }

    subscript(key: UInt64) -> UInt32? {
        var low = 0, high = keys.count
        while low < high {
            let middle = (low + high) / 2
            if keys[middle] < key { low = middle + 1 } else { high = middle }
        }
        return low < keys.count && keys[low] == key ? nodes[low] : nil
    }
}

/// The original node for each copied node on the Mac half. Drive nodes need no storage.
/// The real map's top and an anchor can share a copy. Keep the later node as before.
struct NodeTable: Sendable {
    private var table: [UInt32] = []

    init(reserving count: Int) { table.reserveCapacity(count) }

    subscript(node: UInt32) -> UInt32? {
        Int(node) < table.count && table[Int(node)] != .max ? table[Int(node)] : nil
    }

    mutating func record(_ original: UInt32, at copy: UInt32) {
        let i = Int(copy)
        if i >= table.count {
            while table.count < i { table.append(.max) }
            table.append(original)
        } else if table[i] == .max || table[i] < original {
            table[i] = original
        }
    }
}
