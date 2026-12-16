import Foundation
import Synchronization

/// What was typed in the search field, read once. Words are found in a name or in the names of the folders above it, in
/// any order, and the name itself has to hold at least one of them. Text in double quotes is one word, spaces and all.
/// A word that starts with a dot is how the name ends, `.mp4`, and several endings mean any of them. Capitals don't
/// matter, in any alphabet.
struct SearchQuery: Equatable, Sendable {
    /// The words, folded, each once, longest first: the longest is the rarest, so a name without it is passed over soonest.
    let words: [String]
    /// The endings, folded, each once, with their dot.
    let endings: [String]

    /// Up to this many words, and as many endings: a word's place is a bit in 16.
    static let most = 16

    init(_ text: String) {
        // File names never contain a zero. Passing it to the catalogue could search between two names.
        guard !text.utf8.contains(0) else {
            words = []
            endings = []
            return
        }
        var words: [String] = [], endings: [String] = []
        func add(_ piece: String, quoted: Bool) {
            let folded = Search.fold(piece)
            guard !folded.isEmpty else { return }
            if !quoted, folded.hasPrefix(".") {
                // A dot alone, or only dots, is an ending still being typed.
                guard folded.contains(where: { $0 != "." }) else { return }
                if !endings.contains(folded), endings.count < Self.most { endings.append(folded) }
            } else if !words.contains(folded), words.count < Self.most {
                words.append(folded)
            }
        }
        var piece = "", quoted = false
        for c in text {
            if "\"“”„".contains(c) {
                // A quote ends what came before it, as a space does, and the next quote ends the quoted text.
                add(piece, quoted: quoted)
                piece = ""
                quoted.toggle()
            } else if !quoted, c.isWhitespace {
                add(piece, quoted: false)
                piece = ""
            } else {
                piece.append(c)
            }
        }
        // A quote not closed yet runs to the end, as while it's being typed.
        add(piece, quoted: quoted)
        self.words = words.enumerated()
            .sorted { $0.element.utf8.count != $1.element.utf8.count ? $0.element.utf8.count > $1.element.utf8.count : $0.offset < $1.offset }
            .map(\.element)
        self.endings = endings
    }

    var isEmpty: Bool { words.isEmpty && endings.isEmpty }
    /// One word and no ending: found in names alone, as it always was, by its own loop.
    var isOneWord: Bool { endings.isEmpty && words.count == 1 }
    /// Every word's bit.
    var allWords: UInt16 { UInt16(truncatingIfNeeded: (1 << words.count) - 1) }
    /// What's looked for on its own, the endings first and then the words: a place in `SearchBytes`.
    var pieces: [String] { endings + words }

    /// Whether everything this finds is among what `earlier` found, on the same map in the same folder, so typing on can
    /// look only among that. The endings have to be the same, and each word typed before has to be held by a word now.
    /// Without an ending, each word now has to hold one typed before too: a new word could be in a name whose words were
    /// all in its folders, which the earlier search never listed.
    func narrows(from earlier: SearchQuery) -> Bool {
        guard !isEmpty, !earlier.isEmpty, Set(endings) == Set(earlier.endings) else { return false }
        let oldHeld = earlier.words.allSatisfy { old in words.contains { Search.narrows($0, from: old) } }
        guard endings.isEmpty else { return oldHeld }
        return oldHeld && words.allSatisfy { new in earlier.words.contains { Search.narrows(new, from: $0) } }
    }
}

/// A query's endings and words as plain bytes in memory of its own, the endings first, for checking a great many names,
/// from several threads at once. Read through Swift's arrays, every check counted a reference to them, and threads
/// counting the same reference wait on each other: the small files' search for two letters took 300 ms.
final class SearchBytes: @unchecked Sendable {
    let endings: Int
    let words: Int
    private let bytes: UnsafeMutablePointer<UInt8>
    /// Where each piece's bytes start, and one past the last.
    private let starts: UnsafeMutablePointer<Int>
    private let firsts: UnsafeMutablePointer<UInt8>
    private let uppers: UnsafeMutablePointer<UInt8>
    private let plain: UnsafeMutablePointer<Bool>
    /// Each piece as text, read only for letters beyond A to Z.
    private let texts: [String]

    init(_ query: SearchQuery) {
        texts = query.pieces
        endings = query.endings.count
        words = query.words.count
        let count = texts.count
        let total = texts.reduce(0) { $0 + $1.utf8.count }
        bytes = .allocate(capacity: max(total, 1))
        starts = .allocate(capacity: count + 1)
        firsts = .allocate(capacity: max(count, 1))
        uppers = .allocate(capacity: max(count, 1))
        plain = .allocate(capacity: max(count, 1))
        var at = 0
        for (k, text) in texts.enumerated() {
            starts[k] = at
            for b in text.utf8 {
                bytes[at] = b
                at += 1
            }
            let first = text.utf8.first ?? 0
            firsts[k] = first
            uppers[k] = (first >= 0x61 && first <= 0x7A) ? first - 0x20 : first
            plain[k] = text.utf8.allSatisfy { $0 < 0x80 }
        }
        starts[count] = at
    }

    deinit {
        bytes.deallocate()
        starts.deallocate()
        firsts.deallocate()
        uppers.deallocate()
        plain.deallocate()
    }

    /// Whether a name holds piece `k`.
    @inline(__always) func isIn(_ k: Int, _ p: UnsafePointer<UInt8>, _ length: Int) -> Bool {
        guard plain[k] else { return Search.holdsWide(texts[k], in: p, length: length) }
        return Search.holdsPlain(
            UnsafePointer(bytes + starts[k]), count: starts[k + 1] - starts[k], first: firsts[k], upperFirst: uppers[k], in: p,
            length: length)
    }

    /// Whether a name ends with piece `k`.
    @inline(__always) func ends(_ k: Int, _ p: UnsafePointer<UInt8>, _ length: Int) -> Bool {
        guard plain[k] else {
            return Search.fold(String(decoding: UnsafeBufferPointer(start: p, count: length), as: UTF8.self)).hasSuffix(texts[k])
        }
        let from = starts[k], m = starts[k + 1] - from
        guard length >= m else { return false }
        var j = 0
        while j < m {
            var x = p[length - m + j]
            if x >= 0x41 && x <= 0x5A { x |= 0x20 }
            if x != bytes[from + j] { return false }
            j += 1
        }
        return true
    }

    /// Which words a name holds, as bits.
    @inline(__always) func mask(_ p: UnsafePointer<UInt8>, _ length: Int) -> UInt16 {
        var m: UInt16 = 0
        var j = 0
        while j < words {
            if isIn(endings + j, p, length) { m |= 1 << j }
            j += 1
        }
        return m
    }

    /// Whether a name is a find, with `above` the words already in the folders above it: it ends with one of the
    /// endings, if there are any; each word is in it or above it; and it holds a word itself, unless it has an ending.
    @inline(__always) func holds(_ p: UnsafePointer<UInt8>, _ length: Int, above: UInt16) -> Bool {
        if endings > 0 {
            var k = 0
            while k < endings, !ends(k, p, length) { k += 1 }
            guard k < endings else { return false }
        }
        var own = endings > 0
        var j = 0
        while j < words {
            if above & (1 << j) == 0 {
                guard isIn(endings + j, p, length) else { return false }
                own = true
            }
            j += 1
        }
        if own { return true }
        // Every word is in the folders above: the name has to hold one of them too, or a word would list a whole folder.
        j = 0
        while j < words {
            if isIn(endings + j, p, length) { return true }
            j += 1
        }
        return false
    }
}

/// The words in a folder's name and in the names of the real folders above it, worked out as they're asked for: for
/// narrowing what an earlier search found, a few at a time.
struct FolderWords {
    let bytes: SearchBytes
    let tree: DiskTree
    private var known: [UInt32: UInt16] = [0: 0]

    init(_ bytes: SearchBytes, in tree: DiskTree) {
        self.bytes = bytes
        self.tree = tree
    }

    mutating func of(_ folder: UInt32) -> UInt16 {
        if let m = known[folder] { return m }
        var chain: [UInt32] = []
        var at = folder
        while known[at] == nil {
            chain.append(at)
            at = tree.nodes[Int(at)].parent
        }
        var m = known[at] ?? 0
        for f in chain.reversed() {
            let node = tree.nodes[Int(f)]
            if node.flags & NodeFlag.synthetic == 0 { m |= bytes.mask(UnsafePointer(tree.names + Int(node.nameOffset)), Int(node.nameLength)) }
            known[f] = m
        }
        return m
    }
}

enum Search {
    /// How many of what a search finds on the map are listed: the first in the order chosen.
    static let listed = 120

    /// Every folder and named file the text finds, biggest first (`SearchQuery`). With a folder, only what's inside it, as
    /// the ring shows only that. Nothing, once stopped.
    static func run(_ query: String, in tree: DiskTree, within folder: UInt32 = 0, stop: StopFlag? = nil) -> [UInt32] {
        run(SearchQuery(query), in: tree, within: folder, stop: stop)
    }

    static func run(_ query: SearchQuery, in tree: DiskTree, within folder: UInt32 = 0, stop: StopFlag? = nil) -> [UInt32] {
        guard !query.isEmpty, Int(folder) < tree.count, stop?.isSet != true else { return [] }
        var found: [UInt32]
        if folder != 0, Int(tree.dfsSize[Int(folder)]) < tree.count / 16 {
            // Narrowing already knows how to match an arbitrary list, including the words in each ancestor.
            // Child links follow display order. Restore map order among equal-size matches before the stable sort.
            let candidates = tree.descendants(of: folder, stop: stop)
            found = narrow(candidates, to: query, in: tree, stop: stop)
            found.sort()
        } else {
            found =
                query.isOneWord
                ? matches(query.words[0], in: tree, within: folder, stop: stop)
                : matchesAll(query, in: tree, within: folder, stop: stop)
        }
        guard stop?.isSet != true else { return [] }
        sortBySize(&found, in: tree)
        return found
    }

    /// For each folder of the map, the words in its name and in the names of the real folders above it. Headroom's own
    /// groups have no name on the disk and add nothing. A parent's number is always lower than its children's, so one
    /// pass down the table does it. Files are left at 0: nothing is inside them.
    static func folderWords(_ bytes: SearchBytes, in tree: DiskTree, count n: Int) -> [UInt16] {
        var held = [UInt16](repeating: 0, count: max(n, 1))
        let nodes = tree.nodes, names = tree.names
        held.withUnsafeMutableBufferPointer { held in
            for i in 1..<max(n, 1) {
                let node = nodes[i]
                guard node.flags & NodeFlag.directory != 0 else { continue }
                var m = held[Int(node.parent)]
                if node.flags & NodeFlag.synthetic == 0 { m |= bytes.mask(UnsafePointer(names + Int(node.nameOffset)), Int(node.nameLength)) }
                held[i] = m
            }
        }
        return held
    }

    /// Each worker sees an immutable map. Merge in node order so ties stay stable across runs.
    private static func collect(_ count: Int, stop: StopFlag?, _ scan: @Sendable (Range<Int>) -> [UInt32]) -> [UInt32] {
        guard count > 1 else { return [] }
        let workers = min(6, count / 16_384)
        guard workers > 1 else { return scan(1..<count) }
        let result = Mutex([[UInt32]](repeating: [], count: workers))
        DispatchQueue.concurrentPerform(iterations: workers) { worker in
            if stop?.isSet == true { return }
            let start = max(1, count * worker / workers)
            let end = count * (worker + 1) / workers
            let found = scan(start..<end)
            result.withLock { $0[worker] = found }
        }
        if stop?.isSet == true { return [] }
        var parts = result.withLock { slices in
            defer { slices = [] }
            return slices
        }
        var found: [UInt32] = []
        found.reserveCapacity(parts.reduce(0) { $0 + $1.count })
        for index in parts.indices {
            found += parts[index]
            parts[index] = []
        }
        return found
    }

    /// More than one word, or an ending: the folders' words first, then each node for the words its folders don't have.
    @inline(never)
    private static func matchesAll(_ query: SearchQuery, in tree: DiskTree, within folder: UInt32, stop: StopFlag?) -> [UInt32] {
        let n = tree.count
        let bytes = SearchBytes(query)
        let masks = bytes.words == 0 ? [] : folderWords(bytes, in: tree, count: n)
        return collect(n, stop: stop) { range in
            let nodes = tree.nodes, names = tree.names
            return masks.withUnsafeBufferPointer { held in
                var found: [UInt32] = []
                for i in range {
                    if i & 4095 == 0, stop?.isSet == true { return [] }
                    if folder != 0, i == Int(folder) || !tree.isInside(UInt32(i), folder) { continue }
                    let node = nodes[i]
                    if node.flags & (NodeFlag.anchor | NodeFlag.synthetic | NodeFlag.gone) != 0 { continue }
                    if bytes.holds(
                        UnsafePointer(names + Int(node.nameOffset)), Int(node.nameLength), above: held.isEmpty ? 0 : held[Int(node.parent)])
                    {
                        found.append(UInt32(i))
                    }
                }
                return found
            }
        }
    }

    /// One word, in the map's own order. On its own, so nothing else is compiled into its loop over every node.
    @inline(never)
    private static func matches(_ query: String, in tree: DiskTree, within folder: UInt32, stop: StopFlag?) -> [UInt32] {
        collect(tree.count, stop: stop) { range in
            guard let matcher = Matcher(query, in: tree) else { return [] }
            var found: [UInt32] = []
            for i in range {
                if i & 4095 == 0, stop?.isSet == true { return [] }
                if folder != 0, i == Int(folder) || !tree.isInside(UInt32(i), folder) { continue }
                if matcher.holds(i) { found.append(UInt32(i)) }
            }
            return found
        }
    }

    /// Biggest first, and among the same size in the map's own order. A few thousand are sorted as they are. With more,
    /// comparing two at a time has to look each one's size up again and again all over the table, so they're put in
    /// order a byte of the size at a time, usually reading each size once: a search for one letter took 15 ms, 10 of them sorting.
    /// Apart from the search's own loop: with this written into it, every search was a tenth slower.
    @inline(never)
    static func sortBySize(_ found: inout [UInt32], in tree: DiskTree) {
        let totals = tree.totals, n = found.count
        guard n > 4096 else {
            found.sort { totals[Int($0)] > totals[Int($1)] }
            return
        }
        // Keep the node and one half of the inverted size in eight bytes together. Swift's
        // (UInt64, UInt32) occupies sixteen bytes. Most searches never need the upper size digits.
        let a = vmAlloc(UInt64.self, n), b = vmAlloc(UInt64.self, n)
        defer { vmFree(a, n); vmFree(b, n) }
        let first = ~totals[Int(found[0])]
        var changed: UInt64 = 0
        for i in 0..<n {
            let node = found[i]
            let size = ~totals[Int(node)]
            a[i] = (size << 32) | UInt64(node)
            changed |= size ^ first
        }
        var from = a, to = b
        // The counters are bounded by n and each digit is a byte, plus one slot for the prefix sum.
        withUnsafeTemporaryAllocation(of: Int.self, capacity: 257) { buffer in
            guard let starts = buffer.baseAddress else { return }
            for half in 0...1 {
                if half == 1 {
                    guard changed >> 32 != 0 else { break }
                    for i in 0..<n {
                        let node = from[i] & 0xFFFF_FFFF
                        from[i] = (~totals[Int(node)] & 0xFFFF_FFFF_0000_0000) | node
                    }
                }
                for shift in stride(from: 32, to: 64, by: 8) where (changed >> (half * 32 + shift - 32)) & 0xFF != 0 {
                    starts.initialize(repeating: 0, count: 257)
                    for i in 0..<n { starts[Int(from[i] >> shift & 0xFF) + 1] &+= 1 }
                    for digit in 1..<257 { starts[digit] &+= starts[digit - 1] }
                    for i in 0..<n {
                        let digit = Int(from[i] >> shift & 0xFF)
                        to[starts[digit]] = from[i]
                        starts[digit] &+= 1
                    }
                    swap(&from, &to)
                }
            }
        }
        for i in 0..<n { found[i] = UInt32(truncatingIfNeeded: from[i]) }
    }

    /// Only among what an earlier search found, in its order, for text that `narrows` it, on the same map unchanged.
    static func narrow(_ earlier: [UInt32], to query: String, in tree: DiskTree) -> [UInt32] {
        narrow(earlier, to: SearchQuery(query), in: tree)
    }

    static func narrow(_ earlier: [UInt32], to query: SearchQuery, in tree: DiskTree, stop: StopFlag? = nil) -> [UInt32] {
        guard !query.isEmpty else { return [] }
        var found: [UInt32] = []
        if query.isOneWord {
            guard let matcher = Matcher(query.words[0], in: tree) else { return [] }
            for (i, id) in earlier.enumerated() {
                if i & 4095 == 0, stop?.isSet == true { return [] }
                if Int(id) < tree.count && matcher.holds(Int(id)) { found.append(id) }
            }
        } else {
            let bytes = SearchBytes(query)
            var above = FolderWords(bytes, in: tree)
            for (i, id) in earlier.enumerated() {
                if i & 4095 == 0, stop?.isSet == true { return [] }
                guard Int(id) < tree.count else { continue }
                let node = tree.nodes[Int(id)]
                if node.flags & (NodeFlag.anchor | NodeFlag.synthetic | NodeFlag.gone) != 0 { continue }
                let mask = bytes.words > 0 ? above.of(node.parent) : 0
                if bytes.holds(UnsafePointer(tree.names + Int(node.nameOffset)), Int(node.nameLength), above: mask) { found.append(id) }
            }
        }
        return found
    }

    /// The first `count` of what a search found, in the order chosen: biggest first as it was found, newest first, or by
    /// name. All of them are looked at, so by date the newest show however small, but only `count` are kept in order on
    /// the way: a search for one letter finds over 100,000.
    static func first(_ count: Int, of found: [UInt32], by order: SortBy, in tree: DiskTree) -> [UInt32] {
        guard count > 0 else { return [] }
        guard order != .size else { return Array(found.prefix(count)) }
        let comesFirst: (UInt32, UInt32) -> Bool =
            order == .name
            ? { tree.comesFirst(byName: $0, $1) }
            : { a, b in
                let x = tree.newest[Int(a)], y = tree.newest[Int(b)]
                return x != y ? x > y : tree.comesFirst(byName: a, b)
            }
        guard found.count > count else { return found.sorted(by: comesFirst) }
        // The best so far, with the last of them on top, which anything better takes the place of.
        var kept: [UInt32] = []
        kept.reserveCapacity(count)
        func siftDown(_ start: Int) {
            var i = start
            while true {
                let l = 2 * i + 1, r = l + 1
                var last = i
                if l < kept.count, comesFirst(kept[last], kept[l]) { last = l }
                if r < kept.count, comesFirst(kept[last], kept[r]) { last = r }
                if last == i { return }
                kept.swapAt(i, last)
                i = last
            }
        }
        for node in found {
            if kept.count < count {
                kept.append(node)
                var i = kept.count - 1
                while i > 0 {
                    let up = (i - 1) / 2
                    guard comesFirst(kept[up], kept[i]) else { break }
                    kept.swapAt(up, i)
                    i = up
                }
            } else if comesFirst(node, kept[0]) {
                kept[0] = node
                siftDown(0)
            }
        }
        return kept.sorted(by: comesFirst)
    }

    /// How much what a search found takes, with a folder and what was found inside it counted once.
    static func bytes(of found: [UInt32], in tree: DiskTree, stop: StopFlag? = nil) -> UInt64 {
        guard !found.isEmpty, tree.count > 0, stop?.isSet != true else { return 0 }
        // Sorting a large result by subtree position costs more than the search itself. A parent always comes
        // before its children in the table, so a single forward pass can mark everything covered by a match.
        let n = tree.count
        guard found.count > max(512, n / 32) else {
            return NodeSet(found, in: tree).tops.reduce(UInt64(0)) { $0 &+ tree.totals[Int($1)] }
        }
        var selected = [UInt8](repeating: 0, count: n)
        return selected.withUnsafeMutableBufferPointer { covered in
            for id in found { covered[Int(id)] = 1 }
            var total: UInt64 = covered[0] != 0 ? tree.totals[0] : 0
            for i in 1..<n {
                if i & 8191 == 0, stop?.isSet == true { return 0 }
                if covered[Int(tree.nodes[i].parent)] != 0 {
                    covered[i] = 1
                } else if covered[i] != 0 {
                    total &+= tree.totals[i]
                }
            }
            return total
        }
    }

    /// Whether anything whose name holds the text also holds the earlier text, and so is among what that found. Plain
    /// text is matched as bytes and other text as text, so only other text narrows other text.
    static func narrows(_ query: String, from earlier: String) -> Bool {
        let wanted = fold(query), before = fold(earlier)
        let needle = Array(wanted.utf8), old = Array(before.utf8)
        guard old.allSatisfy({ $0 < 0x80 }) else { return wanted.contains(before) }
        return needle.allSatisfy { $0 < 0x80 } && needle.count >= old.count
            && (0...(needle.count - old.count)).contains { needle[$0..<($0 + old.count)].elementsEqual(old) }
    }

    /// Whether a node's name holds the text, and it's on the disk to be found: not trashed, nor drawn only to fill the ring.
    /// A struct rather than a closure, so its test is inlined into the loop over every node: called through a closure it
    /// made the search 15% slower.
    private struct Matcher {
        let wanted: String
        let needle: [UInt8]
        let first: UInt8
        let upperFirst: UInt8
        let isPlain: Bool
        let nodes: UnsafeMutablePointer<Node>
        let names: UnsafeMutablePointer<UInt8>

        init?(_ query: String, in tree: DiskTree) {
            wanted = Search.fold(query)
            needle = Array(wanted.utf8)
            guard let first = needle.first else { return nil }
            self.first = first
            upperFirst = (first >= 0x61 && first <= 0x7A) ? first - 0x20 : first
            isPlain = needle.allSatisfy { $0 < 0x80 }
            nodes = tree.nodes
            names = tree.names
        }

        @inline(__always) func holds(_ i: Int) -> Bool {
            let n = nodes[i]
            if n.flags & (NodeFlag.anchor | NodeFlag.synthetic | NodeFlag.gone) != 0 { return false }
            let p = UnsafePointer(names + Int(n.nameOffset))
            let length = Int(n.nameLength)
            return isPlain
                ? Search.holdsPlain(needle, first: first, upperFirst: upperFirst, in: p, length: length)
                : Search.holdsWide(wanted, in: p, length: length)
        }
    }

    /// The same, for a word held in memory of its own (`SearchBytes`).
    @inline(__always)
    fileprivate static func holdsPlain(
        _ needle: UnsafePointer<UInt8>, count m: Int, first: UInt8, upperFirst: UInt8, in p: UnsafePointer<UInt8>, length: Int
    ) -> Bool {
        var at = 0
        let last = length - m
        while at <= last {
            let c = p[at]
            if c == first || c == upperFirst {
                var j = 1
                while j < m {
                    var x = p[at + j]
                    if x >= 0x41 && x <= 0x5A { x |= 0x20 }
                    if x != needle[j] { break }
                    j += 1
                }
                if j == m { return true }
            }
            at += 1
        }
        return false
    }

    /// A to Z compare directly as bytes, with no String made per node, so it keeps up with typing on hundreds of thousands of names.
    @inline(__always)
    fileprivate static func holdsPlain(_ needle: [UInt8], first: UInt8, upperFirst: UInt8, in p: UnsafePointer<UInt8>, length: Int) -> Bool {
        var at = 0
        let last = length - needle.count
        while at <= last {
            let c = p[at]
            if c == first || c == upperFirst {
                var j = 1
                while j < needle.count {
                    var x = p[at + j]
                    if x >= 0x41 && x <= 0x5A { x |= 0x20 }
                    if x != needle[j] { break }
                    j += 1
                }
                if j == needle.count { return true }
            }
            at += 1
        }
        return false
    }

    /// Any other letter needs the text itself: Ø and ø have no simple rule in bytes, and å can be stored as one character or as
    /// an a followed by its ring. Only a name with such a letter in it can match, and those are few, so the rest cost one look.
    fileprivate static func holdsWide(_ wanted: String, in p: UnsafePointer<UInt8>, length: Int) -> Bool {
        var at = 0
        while at < length, p[at] < 0x80 { at += 1 }
        guard at < length else { return false }
        return fold(String(decoding: UnsafeBufferPointer(start: p, count: length), as: UTF8.self)).contains(wanted)
    }

    fileprivate static func fold(_ text: String) -> String { text.precomposedStringWithCanonicalMapping.lowercased() }
}
