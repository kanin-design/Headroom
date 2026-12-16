import Foundation

/// File locations in depth-first order. A selection consists of disjoint intervals in that order. Gain calculations
/// only need the counted locations. The inspector also needs aliases pointing into other folders. Eight bytes per link,
/// built once on demand for maps with enough links to justify an index.
struct LinkIndex {
    private struct Entry {
        let position: UInt32
        let start: UInt32
    }

    private let counted: [Entry]
    private let aliases: [Entry]

    init(tree: DiskTree) {
        let links = tree.links
        var entries: [Entry] = []
        var other: [Entry] = []
        entries.reserveCapacity(links.count / 2)
        other.reserveCapacity(links.count / 2)
        var start = 0
        for i in links.indices {
            let link = links[i]
            if link.key != links[start].key { start = i }
            let node = link.file == 0 ? link.dir : link.file
            let entry = Entry(position: tree.dfsIn[Int(node)], start: UInt32(start))
            if link.counted { entries.append(entry) } else { other.append(entry) }
        }
        entries.sort { $0.position < $1.position }
        other.sort { $0.position < $1.position }
        counted = entries
        aliases = other
    }

    private func lowerBound(_ position: UInt32, in groups: [Entry]) -> Int {
        var low = 0, high = groups.count
        while low < high {
            let middle = (low + high) / 2
            if groups[middle].position < position { low = middle + 1 } else { high = middle }
        }
        return low
    }

    func forEach(in set: NodeSet, _ visit: (Int) -> Void) {
        let tree = set.tree
        for top in set.tops {
            let start = tree.dfsIn[Int(top)], end = start + tree.dfsSize[Int(top)]
            var i = lowerBound(start, in: counted)
            while i < counted.count, counted[i].position < end {
                visit(Int(counted[i].start))
                i += 1
            }
        }
    }

    /// Each group once, in its original order, even if several of its paths lie inside this folder.
    func touching(_ node: UInt32, in tree: DiskTree, _ visit: (Int) -> Void) {
        let start = tree.dfsIn[Int(node)], end = start + tree.dfsSize[Int(node)]
        var starts: [UInt32] = []
        for records in [counted, aliases] {
            var i = lowerBound(start, in: records)
            while i < records.count, records[i].position < end {
                starts.append(records[i].start)
                i += 1
            }
        }
        starts.sort()
        var last: UInt32?
        for group in starts where group != last {
            visit(Int(group))
            last = group
        }
    }
}

extension NodeSet {
    /// Filtered lists (such as just video) have their own numbering. A short list is cheaper to scan directly.
    func countedLinks(_ subset: [LinkRecord]? = nil, _ visit: (Range<Int>) -> Void) {
        guard !tops.isEmpty else { return }
        let links = subset ?? tree.links
        func end(after start: Int) -> Int {
            var end = start + 1
            while end < links.count && links[end].key == links[start].key { end += 1 }
            return end
        }
        if subset == nil, links.count >= 512 {
            tree.linkIndex.forEach(in: self) { start in visit(start..<end(after: start)) }
        } else {
            var start = 0
            while start < links.count {
                let next = end(after: start)
                if (start..<next).contains(where: { links[$0].counted && holds(links[$0]) }) { visit(start..<next) }
                start = next
            }
        }
    }
}

extension DiskTree {
    /// A small selection is cheaper to look up. For the whole disk the groups already lie in order.
    func relatedLinks(to node: UInt32, _ visit: (Range<Int>) -> Void) {
        let records = links
        func groupEnd(_ start: Int) -> Int {
            var end = start + 1
            while end < records.count && records[end].key == records[start].key { end += 1 }
            return end
        }
        if records.count >= 512, Int(dfsSize[Int(node)]) < count / 8 {
            linkIndex.touching(node, in: self) { start in visit(start..<groupEnd(start)) }
        } else {
            var start = 0
            while start < records.count {
                let end = groupEnd(start)
                visit(start..<end)
                start = end
            }
        }
    }
}
