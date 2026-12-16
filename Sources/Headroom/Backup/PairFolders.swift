/// Folders take the place that accounts for most of their bytes. Only folders need a row of
/// counters. Files contribute directly to their parent, including those held as ghosts.
enum PairFolders {
    static func annotate(_ places: inout [UInt32: PairPlace], in tree: DiskTree, stop: LockedFlag?) -> Set<UInt32>? {
        guard stop?.value != true else { return nil }
        let n = tree.count, width = PairPlace.allCases.count
        let offset = Mapped<UInt32>(count: n)
        var cells = 0
        for i in 0..<n where tree.nodes[i].has(NodeFlag.directory) {
            offset[i] = UInt32(cells)
            cells += width
        }
        let sizes = Mapped<UInt64>(count: cells)
        var backedUp: Set<UInt32> = []
        for (node, place) in places {
            let parent = Int(tree.nodes[Int(node)].parent)
            sizes[Int(offset[parent]) + place.rawValue] &+= tree.totals[Int(node)]
            if place == .both || place == .moved { backedUp.insert(node) }
        }
        // Children follow their parents in the tree. Stop at the two sides, which have no category themselves.
        for i in stride(from: n - 1, through: 3, by: -1) where tree.nodes[i].has(NodeFlag.directory) {
            guard stop?.value != true else { return nil }
            let base = Int(offset[i]), parent = Int(offset[Int(tree.nodes[i].parent)])
            var all: UInt64 = 0
            var best = 0
            for kind in 0..<width {
                let amount = sizes[base + kind]
                all &+= amount
                sizes[parent + kind] &+= amount
                if amount > sizes[base + best] { best = kind }
            }
            guard all > 0 else { continue }
            if sizes[base + PairPlace.both.rawValue] &+ sizes[base + PairPlace.moved.rawValue] == all {
                backedUp.insert(UInt32(i))
            }
            if places[UInt32(i)] == nil { places[UInt32(i)] = PairPlace(rawValue: best) }
        }
        return backedUp
    }
}
