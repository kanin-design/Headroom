import SunburstKit

/// Folders drawn collapsed, for View › Compact Folders: a folder that is nearly all one subfolder is drawn as one
/// piece with it, "storyboard › boards", and the ring after it shows what's in the last folder of the chain with what's left
/// of the folders before it. Worked out once for a map. The map itself stays as it was read: this only says what the ring
/// draws inside what, so what you select, clean or move is always a real folder.
///
/// The band around the disk is never collapsed: its pieces stand for whole parts of the disk.
///
/// Each piece keeps the key it has with every folder drawn, so turning Compact Folders on or off glides: what's in both
/// pictures moves to its new place, and only the folders collapsed away come and go.
final class FolderChains: @unchecked Sendable {
    /// A folder at least this share one subfolder is drawn as one piece with it.
    static let share = 0.95

    /// A folder and the ones collapsed into it.
    struct Chain {
        /// The folders after the first, in order. The last is the one the chain ends at.
        let links: [UInt32]
        /// What's drawn inside the whole chain, biggest first.
        let inside: [UInt32]
        /// The bytes of the files directly in each folder of the chain.
        let ownBytes: UInt64
    }

    let tree: DiskTree
    /// Whether a folder is part of a chain: its first folder, or one collapsed into it.
    private let inChain: [Bool]
    /// The first folder of each chain, by the folders collapsed into it.
    private let firstOf: [UInt32: UInt32]
    /// Each chain, by its first folder.
    private let chains: [UInt32: Chain]
    /// What's drawn inside a chain: the one after each, 0 after the last.
    private let after: [UInt32: UInt32]
    /// For each folder collapsed into a chain: what turns the key of something in it, drawn in the chain's first folder,
    /// into its key with every folder drawn.
    private let keyShift: [UInt32: UInt64]

    init(_ tree: DiskTree, share: Double = FolderChains.share) {
        self.tree = tree
        let count = tree.count
        let nodes = tree.nodes, totals = tree.totals
        // Each folder's biggest subfolder, if it's nearly all of it and has something in it to show.
        var into = [UInt32](repeating: 0, count: count)
        for p in 1..<max(count, 1) {
            let parent = nodes[p]
            guard parent.firstChild != 0, parent.parent != 0, !parent.has(NodeFlag.synthetic), !parent.has(NodeFlag.gone), totals[p] > 0
            else { continue }
            var best: UInt32 = 0
            var c = parent.firstChild
            while c != 0 {
                if best == 0 || totals[Int(c)] > totals[Int(best)] { best = c }
                c = nodes[Int(c)].nextSibling
            }
            let b = nodes[Int(best)]
            guard b.has(NodeFlag.directory), !b.has(NodeFlag.synthetic), b.firstChild != 0,
                Double(totals[Int(best)]) >= Double(totals[p]) * share
            else { continue }
            into[p] = best
        }
        var inChain = [Bool](repeating: false, count: count)
        var firstOf: [UInt32: UInt32] = [:]
        var chains: [UInt32: Chain] = [:]
        var after: [UInt32: UInt32] = [:]
        var keyShift: [UInt32: UInt64] = [:]
        // A key is made from the key of the folder it's in and its own name: key(x) = step(key(folder)) ^ name(x). This is
        // step(key(folder)), read off any one thing in the folder.
        func stepped(_ folder: UInt32) -> UInt64 {
            let c = nodes[Int(folder)].firstChild
            return RingLayout.pathKey(tree, c) ^ tree.nameKey(of: c)
        }
        for p in 1..<max(count, 1) where into[p] != 0 {
            // A chain starts at a folder that isn't itself collapsed into the one it's in.
            let parent = Int(nodes[p].parent)
            if into[parent] == UInt32(p) { continue }
            var members = [UInt32(p)]
            var at = p
            while into[at] != 0 {
                at = Int(into[at])
                members.append(UInt32(at))
            }
            var inside: [UInt32] = []
            var ownBytes: UInt64 = 0
            let first = stepped(UInt32(p))
            for (i, member) in members.enumerated() {
                let next = i + 1 < members.count ? members[i + 1] : 0
                var c = nodes[Int(member)].firstChild
                while c != 0 {
                    if c != next { inside.append(c) }
                    c = nodes[Int(c)].nextSibling
                }
                ownBytes &+= nodes[Int(member)].bytes
                inChain[Int(member)] = true
                if i > 0 {
                    firstOf[member] = UInt32(p)
                    keyShift[member] = stepped(member) ^ first
                }
            }
            inside.sort { totals[Int($0)] > totals[Int($1)] }
            for (i, c) in inside.enumerated() { after[c] = i + 1 < inside.count ? inside[i + 1] : 0 }
            chains[UInt32(p)] = Chain(links: Array(members.dropFirst()), inside: inside, ownBytes: ownBytes)
        }
        self.inChain = inChain
        self.firstOf = firstOf
        self.chains = chains
        self.after = after
        self.keyShift = keyShift
    }

    /// The chain a folder starts, if it starts one.
    func chain(_ node: UInt32) -> Chain? { chains[node] }

    /// The folder the ring draws for this one: the first of its chain if it's collapsed into one, or itself.
    @inline(__always) func drawn(_ node: UInt32) -> UInt32 {
        guard Int(node) < inChain.count, inChain[Int(node)] else { return node }
        return firstOf[node] ?? node
    }

    // What the ring asks, where a chain answers differently from the map.

    @inline(__always) func firstChild(of node: UInt32) -> UInt32? {
        guard Int(node) < inChain.count, inChain[Int(node)], let chain = chains[node] else { return nil }
        return chain.inside.first ?? 0
    }

    @inline(__always) func nextSibling(of node: UInt32) -> UInt32? {
        let parent = tree.nodes[Int(node)].parent
        guard Int(parent) < inChain.count, inChain[Int(parent)] else { return nil }
        return after[node]
    }

    /// What to change a node's name key by, so it keys as it does with every folder drawn: nonzero only for what's in a
    /// folder collapsed into another.
    @inline(__always) func keyShift(of node: UInt32) -> UInt64 {
        let parent = tree.nodes[Int(node)].parent
        guard Int(parent) < inChain.count, inChain[Int(parent)] else { return 0 }
        return keyShift[parent] ?? 0
    }

    @inline(__always) func ownSize(of node: UInt32) -> UInt64? {
        guard Int(node) < inChain.count, inChain[Int(node)] else { return nil }
        return chains[node]?.ownBytes
    }
}
