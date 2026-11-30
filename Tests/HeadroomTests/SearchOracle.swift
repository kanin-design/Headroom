import Foundation

@testable import Headroom

/// What a search should find, worked out the slow way: each name, and the names of the folders above it, tested with
/// plain string operations. The fast searches have to agree with it.
enum SearchOracle {
    /// Whether a name holds a word: A to Z compared as bytes, capitals or not, as the search compares them; anything else
    /// as text, composed and in small letters.
    static func holds(_ name: String, _ word: String) -> Bool {
        if word.utf8.allSatisfy({ $0 < 0x80 }) {
            let hay = name.utf8.map { $0 >= 0x41 && $0 <= 0x5A ? $0 | 0x20 : $0 }, needle = Array(word.utf8)
            guard hay.count >= needle.count else { return false }
            return (0...(hay.count - needle.count)).contains { Array(hay[$0..<($0 + needle.count)]) == needle }
        }
        return name.precomposedStringWithCanonicalMapping.lowercased().contains(word)
    }

    static func ends(_ name: String, _ ending: String) -> Bool {
        if ending.utf8.allSatisfy({ $0 < 0x80 }) {
            let hay = name.utf8.map { $0 >= 0x41 && $0 <= 0x5A ? $0 | 0x20 : $0 }
            return hay.count >= ending.utf8.count && Array(hay.suffix(ending.utf8.count)) == Array(ending.utf8)
        }
        return name.precomposedStringWithCanonicalMapping.lowercased().hasSuffix(ending)
    }

    /// The rule: it ends with one of the endings, if any; every word is in the name or a folder above it; and the name
    /// holds a word itself, unless there's an ending.
    static func finds(_ query: SearchQuery, name: String, above: [String]) -> Bool {
        if !query.endings.isEmpty, !query.endings.contains(where: { ends(name, $0) }) { return false }
        for word in query.words where !holds(name, word) && !above.contains(where: { holds($0, word) }) { return false }
        return !query.endings.isEmpty || query.words.contains { holds(name, $0) }
    }

    /// The real folders above a node, by name: the map's own groups have none.
    static func folders(above node: UInt32, in tree: DiskTree) -> [String] {
        var out: [String] = []
        var at = tree.nodes[Int(node)].parent
        while at != 0 {
            let n = tree.nodes[Int(at)]
            if !n.has(NodeFlag.synthetic) { out.append(rawName(at, in: tree)) }
            at = n.parent
        }
        return out
    }

    /// A node's name as stored, which for an anchor is its whole path.
    static func rawName(_ node: UInt32, in tree: DiskTree) -> String {
        let n = tree.nodes[Int(node)]
        return String(decoding: UnsafeBufferPointer(start: tree.names + Int(n.nameOffset), count: Int(n.nameLength)), as: UTF8.self)
    }

    /// Everything on the map a search should list, within a folder or the whole map.
    static func onMap(_ text: String, in tree: DiskTree, within folder: UInt32 = 0) -> Set<UInt32> {
        let query = SearchQuery(text)
        guard !query.isEmpty else { return [] }
        var out = Set<UInt32>()
        for i in 1..<tree.count {
            let id = UInt32(i), n = tree.nodes[i]
            if n.flags & (NodeFlag.anchor | NodeFlag.synthetic | NodeFlag.gone) != 0 { continue }
            if folder != 0, id == folder || !tree.isInside(id, folder) { continue }
            if finds(query, name: rawName(id, in: tree), above: folders(above: id, in: tree)) { out.insert(id) }
        }
        return out
    }
}
