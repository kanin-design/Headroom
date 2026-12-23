import AppKit
import SwiftUI

/// What you're pointing at in the panel.
struct Pointing {
    var id: String
    var title: String
    var bytes: UInt64
    var color: Lab
    /// What it lit on the ring.
    var lit: [UInt32] = []
}

/// Which row in the panel lit the ring last, so that leaving a row puts out only its own light. Going straight from one row
/// to the next, the next one's arrival can come before the last one's leaving, and then that leaving is too late to say
/// anything.
struct PanelLight {
    /// The row, by what it lit, or by a key of its own where two rows can light the same thing.
    private(set) var owner: AnyHashable?

    mutating func take(_ owner: AnyHashable) { self.owner = owner }

    /// The pointer left `owner`'s row. True when the ring still shows that row's light, which is then let go; false when
    /// another row has lit the ring since, which keeps it.
    mutating func release(_ owner: AnyHashable) -> Bool {
        guard self.owner == owner else { return false }
        self.owner = nil
        return true
    }
}

/// What the Free Up panel displays, which rows it opens and how those rows light the map.
extension AppModel {
    // MARK: What's shown

    /// The list always shows what's in the picture you're looking at.
    func refreshShownRows() {
        guard let tree else {
            boxes = []
            shownRows = []
            return
        }
        let kept = Set(plan.kept.map(\.id))
        // Opening a row sends the ring into its folder so its files can be seen. The list you opened it in stays put.
        var focus = focus
        if expandedRow != nil, let opened = expandedFocus, tree.isInside(focus, opened) { focus = focusBeforeExpanding ?? focus }
        var page = Sections.boxes(from: suggestions.sections, others: suggestions.others, tree: tree, focus: focus, kept: kept)
        // While a clean is waiting to be emptied, the Trash is that step, not one more suggestion.
        if afterClean != nil {
            for at in page.indices { page[at].rows.removeAll { $0.action == .emptyTrash } }
            page.removeAll { $0.rows.isEmpty }
        }
        page.insert(contentsOf: pickedByHand(in: tree, besides: page.flatMap(\.rows)), at: 0)
        boxes = page
        shownRows = page.flatMap(\.rows)
        rowsOfferingOtherCopies = Set(shownRows.filter { $0.otherCopiesTitle != nil }.map(\.id))
        rowOfNode = [:]
        for (at, row) in shownRows.enumerated() {
            for node in row.nodes where rowOfNode[node] == nil { rowOfNode[node] = at }
        }
        rowColours = Sections.colours(for: page)
        mapColours = reclaim?.rowIDs.map { rowColours[$0]?.linearP3 } ?? []
        boxOfRow = [:]
        for box in page {
            for row in box.rows { boxOfRow[row.id] = box.id }
        }
        refreshRowStates()
    }

    /// What you clicked on the ring that isn't part of any suggestion has a box too, so it can be seen and taken back. What
    /// an agent selected has a box of its own, under the agent's name, with all of it: that's the list you were asked to
    /// look over, whether or not a suggestion holds some of it too.
    private func pickedByHand(in tree: DiskTree, besides listed: [WinRow]) -> [Box] {
        let picked = plan.items.filter { $0.isPickedByHand }
        guard !picked.isEmpty else { return [] }
        let inSuggestions = NodeSet(listed.flatMap(\.nodes), in: tree)
        func rows(of items: [PlanItem], saying detail: String, all: Bool) -> [WinRow] {
            items.compactMap { item -> WinRow? in
                let nodes = (planPlaces.nodes[item.id] ?? []).filter { focus == 0 || tree.isInside($0, focus) }
                guard !nodes.isEmpty, all || !nodes.allSatisfy({ inSuggestions.contains($0) }) else { return nil }
                let bytes = nodes.reduce(UInt64(0)) { $0 &+ tree.totals[Int($1)] }
                var row = WinRow(
                    id: item.id, title: item.title, subtitle: item.note, detail: detail, tier: item.tier, nodes: nodes, bytes: bytes,
                    paperBytes: bytes,
                    action: .trash, command: nil, bundleID: nil)
                row.stepAfterPlanning = item.step
                return row
            }
        }
        // What an agent found that the map has no place for: newer than the map, or too small for it. Counted, not listed.
        func unlisted(_ items: [PlanItem]) -> Int {
            items.filter { (planPlaces.nodes[$0.id] ?? []).isEmpty && planPlaces.loose[$0.id] != nil }.count
        }
        var boxes: [Box] = []
        var agents: [String] = []
        for name in picked.compactMap(\.agent) where !agents.contains(name) { agents.append(name) }
        for name in agents {
            let items = picked.filter { $0.agent == name }
            // Largest first, so what matters most is at the top of what you're asked to look over.
            let theirs = rows(of: items, saying: UIText.Inspector.FreeUp.selectedByAgent(name), all: true).sorted { $0.bytes > $1.bytes }
            if !theirs.isEmpty {
                boxes.append(
                    Box(
                        id: "agent:" + name, title: UIText.Inspector.FreeUp.selectedBy(name),
                        detail: UIText.Inspector.FreeUp.boxCount(theirs.count, notOnMap: unlisted(items)),
                        color: Palette.Box.hand,
                        rows: theirs))
            }
        }
        let own = rows(of: picked.filter { $0.agent == nil }, saying: UIText.Inspector.FreeUp.selectedByYou, all: false)
        if !own.isEmpty {
            boxes.append(
                Box(
                    id: "hand", title: UIText.Inspector.FreeUp.selectedManually, detail: UIText.Inspector.FreeUp.boxCount(own.count, notOnMap: 0),
                    color: Palette.Box.hand, rows: own))
        }
        return boxes
    }

    private func refreshRowStates() {
        guard tree != nil else { return }
        let planned = plannedTest()
        let set = planPlaces.set
        let back = planPlaces.back
        var states: [String: TickState] = [:]
        func state(_ nodes: [UInt32]) -> TickState {
            // Only the things this row stands for: anything else is just near it.
            guard set != nil, !nodes.isEmpty else { return .none }
            var covered = 0
            var partly = false
            for node in nodes {
                if planned(node) {
                    covered += 1
                    if back?.hasAny(inside: node) == true { partly = true }
                } else if set?.hasAny(inside: node) == true {
                    partly = true
                }
            }
            if covered == nodes.count && !partly { return .all }
            return covered > 0 || partly ? .some : .none
        }
        // A row can also hold files too small for the map, which are ticked by path.
        func whole(_ row: WinRow) -> TickState {
            let onMap = state(row.nodes)
            guard !row.extraPaths.isEmpty, row.action == .trash else { return onMap }
            let planned = Set(planPlaces.loose[row.id] ?? [])
            let count = row.extraPaths.filter { planned.contains(PathMath.visible($0)) }.count
            let small: TickState = count == 0 ? .none : (count == row.extraPaths.count ? .all : .some)
            if row.nodes.isEmpty || onMap == small { return small }
            return .some
        }
        for row in shownRows {
            states[row.id] = whole(row)
            for part in row.parts { states[part.id] = whole(part) }
        }
        func stateOf(_ box: Box) {
            let all = box.rows.map { states[$0.id] ?? .none }
            // A box with nothing ticked has no entry, as before.
            states[box.id] = all.allSatisfy { $0 == .all } ? .all : (all.allSatisfy { $0 == .none } ? nil : .some)
            box.kids.forEach(stateOf)
        }
        boxes.forEach(stateOf)
        rowStates = states
    }

    // MARK: Pointing

    /// You're pointing at this in the panel. The ring lights the same files, the names around it follow, and the free space shows
    /// what it would add. Moving from row to row doesn't flicker, because letting go waits a moment for the next one.
    func point(at box: Box?, row: WinRow? = nil) {
        guard let tree else { return }
        pointingTask?.cancel()
        guard let box else {
            pointingTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(70))
                guard let self, !Task.isCancelled else { return }
                // Its light goes with it, unless a row that lights without pointing, such as a file in an opened row, has
                // lit the ring since.
                let lit = self.pointing?.lit
                self.pointing = nil
                if lit.map({ self.panelLight.release($0) }) ?? true { self.highlight(nodes: []) }
                Motion.animate(.easeOut(duration: 0.16)) { self.chart.namer = HeadroomNames(model: self) }
            }
            return
        }
        let id = row?.id ?? box.id
        guard pointing?.id != id else { return }
        let rows = row.map { [$0] } ?? box.rows
        let bytes = rows.reduce(UInt64(0)) { $0 &+ $1.gain }
        let color = row.flatMap { rowColours[$0.id] } ?? box.color
        let lit = rows.flatMap(\.nodes)
        pointing = Pointing(id: id, title: row?.title ?? box.title, bytes: bytes, color: color, lit: lit)
        panelLight.take(lit)
        highlight(nodes: lit)
        // The biggest of what's lit gets its name around the ring.
        var picks: [(at: Int, name: HeadroomNames.Named)] = []
        let layout = engine.layout
        for one in rows.prefix(40) {
            guard let at = layout.bestPiece(for: one.nodes, in: tree), !picks.contains(where: { $0.at == at }) else { continue }
            picks.append((at, HeadroomNames.Named(nodes: one.nodes, title: one.title, value: formatBytes(one.gain))))
        }
        picks.sort { layout.pieces[$0.at].size > layout.pieces[$1.at].size }
        Motion.animate(.easeOut(duration: 0.14)) {
            chart.namer = HeadroomNames(model: self, only: picks.prefix(7).map(\.name))
        }
    }

    /// The same with nothing to put out: the ring has let go of the list's light already.
    func forgetPointing() {
        pointingTask?.cancel()
        if let lit = pointing?.lit { _ = panelLight.release(lit) }
        pointing = nil
        Motion.animate(.easeOut(duration: 0.16)) { chart.namer = HeadroomNames(model: self) }
    }

    /// The pointer left the box or row `id` in the panel. What it pointed at goes, unless something else is pointed at by
    /// now: going straight from one row to the next, the next one's arrival can come first.
    func stopPointing(at id: String) {
        guard pointing?.id == id else { return }
        point(at: nil)
    }

    /// A row in the panel that doesn't point lights these on the ring: a file in an opened row, a search's find. `owner` is
    /// the row: what it lights, unless two rows can light the same.
    func light(_ nodes: [UInt32], for owner: AnyHashable? = nil) {
        panelLight.take(owner ?? AnyHashable(nodes))
        highlight(nodes: nodes)
    }

    /// The same for one thing, lit as if the pointer were on it there, so the middle says what it is.
    func light(pointingAt node: UInt32, for owner: AnyHashable? = nil) {
        panelLight.take(owner ?? AnyHashable([node]))
        highlight(node: node)
    }

    /// The pointer left `owner`'s row: its light goes, and `next` lights instead, unless another row has lit the ring since.
    func letGo(of owner: AnyHashable, lighting next: [UInt32] = []) {
        guard panelLight.release(owner) else { return }
        if !next.isEmpty { panelLight.take(next) }
        highlight(nodes: next)
    }

    // MARK: Showing the after

    func setPreviewAfter(_ on: Bool) {
        guard on != previewingAfter, tree != nil else { return }
        if on, planNumbers.total == 0 || mode != .freeUp || planNumbers.after == nil { return }
        previewingAfter = on
        // The names are for the disk as it is: they step aside while the after shows.
        Motion.animate(.easeOut(duration: 0.12)) { chart.showsLabels = !on }
        refreshRing(.settle)
    }

    // MARK: Opening things

    func toggleExpanded(_ row: WinRow) {
        guard let tree else { return }
        if expandedRow == row.id {
            expandedRow = nil
            expandedFocus = nil
            if let back = focusBeforeExpanding {
                focusBeforeExpanding = nil
                go(to: back)
            }
            return
        }
        expandedRow = row.id
        // The ring goes to the files you're now looking at, when they're all in one place.
        if row.nodes.count == 1, let node = row.nodes.first {
            let isFolder = tree.nodes[Int(node)].firstChild != 0
            let target = isFolder ? node : tree.nodes[Int(node)].parent
            if target != focus, target != 0 {
                focusBeforeExpanding = focusBeforeExpanding ?? focus
                expandedFocus = target
                zoom(into: target)
            }
        }
    }

    func innerNodes(of row: WinRow) -> [UInt32] {
        guard let tree else { return [] }
        if row.nodes.count > 1 { return row.nodes.sorted { tree.totals[Int($0)] > tree.totals[Int($1)] } }
        guard let node = row.nodes.first else { return [] }
        return tree.children(node).filter { tree.totals[Int($0)] > 0 }.sorted { tree.totals[Int($0)] > tree.totals[Int($1)] }
    }
}
