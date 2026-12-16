import Foundation

extension BackupSummary {
    static func calculate(_ items: [BackupItem], in tree: DiskTree?) -> BackupSummary {
        BackupEstimate(items, in: tree).summary
    }
}

/// The preview and the running job use the same allocation. A file with several paths contributes once,
/// when its last selected path succeeds. A failure leaves at least one path holding those bytes.
struct BackupEstimate {
    private(set) var summary: BackupSummary
    private var individual: [String: UInt64] = [:]
    private var groupOf: [String: Int] = [:]
    private var groups: [(remaining: Int, bytes: UInt64)] = []

    init(_ items: [BackupItem], in tree: DiskTree?) {
        summary = BackupSummary(files: items.count, bytes: items.reduce(0) { $0 &+ $1.bytes })
        var pathOf: [UInt32: String] = [:]
        for item in items {
            if let tree, let node = tree.find(visible: item.path) ?? tree.find(path: item.path) {
                pathOf[node] = item.path
            } else {
                individual[item.path] = item.bytes
                summary.frees &+= item.bytes
            }
        }
        guard let tree, !pathOf.isEmpty else { return }
        let nodes = Array(pathOf.keys)
        let effect = Accounting.effect(of: nodes, except: [], in: tree)
        summary.frees &+= effect.total
        for (node, path) in pathOf {
            let bytes = effect.perTop[node] ?? 0
            individual[path] = bytes
            if bytes < 1_000_000 { summary.freesNothing.insert(path) }
        }
        // Only files are selectable in Backup. Even a zero-byte alias is needed to release the group.
        guard !tree.links.isEmpty else { return }
        let selected = NodeSet(nodes, in: tree)
        let links = tree.links
        selected.countedLinks { group in
            guard group.count > 1, group.allSatisfy({ pathOf[links[$0].file] != nil }) else { return }
            let bytes = links[group.lowerBound].bytes
            let index = groups.count
            groups.append((group.count, bytes))
            for i in group {
                guard let path = pathOf[links[i].file] else { continue }
                groupOf[path] = index
                individual[path] = nil
                if bytes >= 1_000_000 { summary.freesNothing.remove(path) }
            }
        }
    }

    mutating func moved(_ path: String) -> UInt64 {
        if let index = groupOf.removeValue(forKey: path) {
            groups[index].remaining -= 1
            return groups[index].remaining == 0 ? groups[index].bytes : 0
        }
        return individual.removeValue(forKey: path) ?? 0
    }
}
