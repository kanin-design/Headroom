import SwiftUI

/// Which pieces of the ring are named, and what they're called, in each view. SunburstKit finds where the names fit.
@MainActor
struct HeadroomNames: SunburstNamer {
    /// Something to name at the side, by what it names: its piece is found in each picture as it's drawn.
    struct Named {
        var nodes: [UInt32]
        var title: String
        var value: String
    }

    let model: AppModel
    /// Just these at the sides: what you're pointing at in the panel.
    var only: [Named]?

    /// Which view's names: the one on screen, or Free Up's for what's pointed at in its list.
    private var lens: Lens { only == nil ? model.labelLens : .freeUp }

    /// Inside the pieces, biggest first. Only in the Map view: elsewhere most of the ring is dimmed on purpose. In Free Up,
    /// only free space.
    func inside(_ p: Piece) -> (title: String, value: String)? {
        let lens = lens
        guard lens == .map || lens == .freeUp || lens == .backup, let tree = model.tree else { return nil }
        if lens == .freeUp && p.role != .room { return nil }
        return (p.role == .room ? UIText.RingNames.free : model.ringName(p.node), tree.sizeText(p.node))
    }

    /// Out at the sides: what's big but can't hold its own name, or what this view's lists point at.
    func sides(_ layout: RingLayout, order ranked: [Int], named: inout LabelPlacer.Placed) -> [LabelPlacer.Pick] {
        guard let tree = model.tree else { return [] }
        typealias Candidate = LabelPlacer.Pick
        if let only {
            var picks: [Candidate] = []
            for one in only {
                guard let at = layout.bestPiece(for: one.nodes, in: tree), !picks.contains(where: { $0.index == at }) else { continue }
                picks.append(Candidate(index: at, title: one.title, value: one.value, score: Double(layout.pieces[at].size)))
            }
            return picks
        }
        var candidates: [Candidate] = []
        switch lens {
        case .map, .backup:
            candidates = LabelPlacer.bigPieces(layout: layout, order: ranked, named: &named) { p in
                (model.ringName(p.node), tree.sizeText(p.node))
            }
        case .changes:
            for row in model.changeRows.prefix(18) {
                if let i = layout.nearestPiece(to: row.node, tree: tree), !candidates.contains(where: { $0.index == i }) {
                    // What grew has a plus. What's gone untouched is just how much.
                    let size = formatBytes(UInt64(max(row.delta, 0)))
                    candidates.append(
                        Candidate(
                            index: i, title: row.title, value: model.changeWindow.isUntouched ? size : UIText.RingNames.grew(size),
                            score: Double(row.delta)))
                }
            }
        case .copies:
            if let id = model.pointedCopyGroup, let group = model.copyGroupsHere.first(where: { $0.id == id }) {
                // Pointing at a set: where each of its copies is, and which one stays, as pointing at a box names its things. A row
                // of many files in the same folders names the folders.
                let byFolder = group.files > 1 || (group.kind != .duplicate && group.keepers.count > 1)
                let nodes =
                    byFolder
                    ? (group.homes.isEmpty ? [group.home] : group.homes) + group.others
                    : (group.kind == .duplicate ? group.keepers + group.extras : group.nodes)
                let parents = nodes.map { tree.nodes[Int($0)].parent }
                let shown = Array(nodes.prefix(10))
                // Where each one is, said so that no two read the same.
                let places = CopiesMap.places(
                    shown.map { tree.nodes[Int($0)].has(NodeFlag.directory) ? $0 : tree.nodes[Int($0)].parent }, in: tree, short: true)
                for (at, node) in shown.enumerated() where node != 0 {
                    // Copies too small to show apart, or side by side, can share a piece of the ring: each still gets its own name.
                    guard let i = layout.nearestPiece(to: node, tree: tree) else { continue }
                    let n = tree.nodes[Int(node)]
                    let isFolder = n.has(NodeFlag.directory)
                    // Copies side by side in one folder are named by their own names, which is what tells them apart; the others
                    // by where they are, which a folder's name alone wouldn't say.
                    let beside = !isFolder && parents.filter { $0 == n.parent }.count > 1
                    let title = beside ? model.displayName(node) : places[at]
                    let stays = node == group.home || group.homes.contains(node) || group.keepers.contains(node)
                    let bytes =
                        byFolder
                        ? group.extras.filter { tree.nodes[Int($0)].parent == node }.reduce(UInt64(0)) { $0 &+ tree.nodes[Int($1)].bytes } : n.bytes
                    let value =
                        switch group.kind {
                        case .duplicate: stays ? UIText.RingNames.keep : formatBytes(bytes)
                        case .sameFile: UIText.RingNames.hardlink
                        case .sharedCopy: UIText.RingNames.clone
                        case .alias, .broken: stays ? UIText.RingNames.target : UIText.RingNames.symlink
                        }
                    candidates.append(
                        Candidate(
                            index: i, title: title, value: value, score: Double(bytes) + (stays ? 1e15 : 0),
                            salt: UInt64(node) &* 0x9E37_79B9_7F4A_7C15))
                }
            } else {
                // The biggest sets, named at the copy to keep. Hardlinks, clones and symlinks take no extra space, so they're
                // named when you point at them.
                for group in model.copyGroupsHere.prefix(24) where group.kind == .duplicate {
                    if let i = layout.nearestPiece(to: group.home, tree: tree), !candidates.contains(where: { $0.index == i }) {
                        candidates.append(Candidate(index: i, title: group.title, value: formatBytes(group.back), score: Double(group.back)))
                    }
                }
            }
        case .freeUp:
            // Things spread over many places are lit up from the panel. A line to just one of them would mislead.
            let bar = Double(max(tree.capacityBytes, 1)) * 0.002
            // What's in use lately is folded away in the list, so it doesn't take up a name here unless it's planned.
            for row in model.shownRows.sorted(by: { $0.gain > $1.gain }).prefix(40)
            where row.action != .restart && row.action != .softwareUpdate && row.nodes.count <= 3 && Double(row.gain) >= bar
                && !(row.inUse != nil && row.tier <= .rebuilds && model.rowStates[row.id] == TickState.none)
            {
                let biggest = row.nodes.max { tree.totals[Int($0)] < tree.totals[Int($1)] }
                if let biggest, let i = layout.nearestPiece(to: biggest, tree: tree), !candidates.contains(where: { $0.index == i }) {
                    candidates.append(Candidate(index: i, title: row.title, value: formatBytes(row.gain), score: Double(row.gain)))
                }
            }
            // What's been moved is on its way out through here.
            if let after = model.afterClean, after.state == .waiting, let trash = model.trashNode(in: tree),
                let i = layout.nearestPiece(to: trash, tree: tree)
            {
                candidates.removeAll { $0.index == i }
                candidates.insert(
                    Candidate(index: i, title: UIText.RingNames.inTheTrash, value: tree.sizeText(trash), score: .greatestFiniteMagnitude), at: 0)
            }
        }
        return candidates
    }

    /// A name just outside a piece that's already named would say nearly the same thing. Not a copy's: each is a place of
    /// its own, however near the others it is.
    var leavesOutRepeats: Bool { !(lens == .copies && model.pointedCopyGroup != nil) }
}

/// The names around the ring, from the chart, each at the side with the menu of what it names.
struct LabelsLayer: View {
    let model: AppModel
    /// Where the ring is, as the ring itself is told: the names follow it while it moves.
    let ring: RingGeometry

    var body: some View {
        SunburstChartLabels(model.chart, width: ring.mapWidth, ring: RingPlacement(center: ring.center, radius: ring.radius)) {
            NamedLabel(model: model, node: $0.node)
        }
    }
}

/// A name at the side is the thing it names: its menu, and what agents and ⌘C see.
private struct NamedLabel: ViewModifier {
    let model: AppModel
    let node: UInt32

    func body(content: Content) -> some View { content.named(NamedThing(node), in: model) }
}
