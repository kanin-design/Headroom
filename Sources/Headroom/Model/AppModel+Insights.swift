import AppKit
import Observation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

extension AppModel {
    /// What Free Up and Changes are worked out from, taken on the main thread for working them out off it.
    struct InsightInputs {
        let rules: RuleBook
        let window: ChangeWindow
        let running: Set<String>
        let facts: Facts
        let kept: [PlanList.KeptThing]
    }

    /// Free Up's suggestions, which one each folder belongs to, and Changes, all for one tree, so they're adopted together.
    struct WorkedOut {
        let suggestions: Suggestions
        let reclaim: ReclaimMap
        let change: ChangeMap
        let changeRows: [ChangeRow]
        let window: ChangeWindow
    }

    var insightInputs: InsightInputs {
        InsightInputs(rules: rules, window: changeWindow, running: runningBundleIDs(), facts: facts, kept: plan.kept)
    }

    nonisolated static func workOut(_ tree: DiskTree, from input: InsightInputs) -> WorkedOut {
        let (wins, map) = suggest(tree: tree, rules: input.rules, running: input.running, facts: input.facts, kept: input.kept)
        let change = changeMap(tree: tree, window: input.window, rules: input.rules, facts: input.facts)
        return WorkedOut(
            suggestions: wins, reclaim: map, change: change, changeRows: change.rows(tree: tree, rules: input.rules), window: input.window)
    }

    func adopt(_ worked: WorkedOut) {
        reclaim = worked.reclaim
        suggestions = worked.suggestions
        recommendedInUse = []
        winsScanID = tree?.scanID
        // Another window may have been picked while this was worked out, and then that one is worked out again.
        if worked.window == changeWindow {
            show(worked.change, worked.changeRows)
        } else if let tree {
            let current = Self.changeMap(tree: tree, window: changeWindow, rules: rules, facts: facts)
            show(current, current.rows(tree: tree, rules: rules))
        }
        refreshShownRows()
        refreshPlanNumbers()
    }

    /// What could go in this tree, and which suggestion each folder belongs to. One piece of work, so the two always match.
    nonisolated static func suggest(
        tree: DiskTree, rules: RuleBook, running: Set<String>, facts: Facts, kept: [PlanList.KeptThing]
    ) -> (Suggestions, ReclaimMap) {
        let wins = Wins.build(tree: tree, rules: rules, running: running, facts: facts)
        let built = Sections.build(from: wins, tree: tree, facts: facts)
        return (built, reclaimMap(tree: tree, built, kept: kept))
    }

    nonisolated static func reclaimMap(tree: DiskTree, _ suggestions: Suggestions, kept: [PlanList.KeptThing]) -> ReclaimMap {
        let ids = Set(kept.map(\.id))
        return ReclaimMap(tree: tree, rows: suggestions.rows.filter { !ids.contains($0.id) })
    }

    private func runningBundleIDs() -> Set<String> {
        var running = Set<String>()
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier { running.insert(id) }
            if let name = app.localizedName { running.insert(Wins.runningKey(name: name)) }
        }
        return running
    }

    // MARK: Insights, worked out off the main thread

    /// Numbers changed within the same tree, after moving something to the Trash.
    func rebuildInsights() {
        guard let tree else { return }
        let version = treeVersion
        let input = insightInputs
        Task.detached(priority: .userInitiated) {
            let worked = Self.workOut(tree, from: input)
            await MainActor.run {
                guard self.treeVersion == version, self.tree === tree else { return }
                self.adopt(worked)
                // What went to the Trash isn't a copy any more.
                if self.copies != nil { self.rebuildCopies() }
                if self.view != .map { self.relayout(.recolor) }
            }
        }
    }

    func setChangeWindow(_ window: ChangeWindow) {
        changeWindow = window
        guard let tree else { return }
        let change = Self.changeMap(tree: tree, window: window, rules: rules, facts: facts)
        show(change, change.rows(tree: tree, rules: rules))
        if view == .changes { relayout(.recolor) }
    }

    /// The map for a Changes window. Looking back at what's gone untouched also needs to know what to leave out, and what
    /// you're known to have used lately.
    nonisolated static func changeMap(tree: DiskTree, window: ChangeWindow, rules: RuleBook, facts: Facts) -> ChangeMap {
        guard case .untouched(let days) = window else { return ChangeMap(tree: tree, window: window) }
        return ChangeMap(tree: tree, window: window, rules: rules, used: ChangeMap.usedRecently(facts, in: tree, days: days))
    }

    func show(_ change: ChangeMap, _ rows: [ChangeRow]) {
        changes = change
        changesScanID = tree?.scanID
        // A comparison counts down from free space, and what's untouched is the whole of it. Otherwise it's what the whole
        // disk's list adds up to.
        changeTotal = change.usesHistory || change.isUntouched ? change.total : rows.reduce(0) { $0 + $1.delta }
        changeCaption = change.caption
        changeSince = change.shortCaption
        changeUsesHistory = change.usesHistory
        refreshChangeRows(wholeDisk: rows)
    }

    /// What the inspector lists of it: the biggest, until you ask for the rest.
    func changesListed(shrinking: Bool) -> [ChangeRow] {
        let rows = shrinking ? changeShrank : changeRows
        return changesListedInFull.contains(shrinking ? "shrank" : "grew") ? rows : Array(rows.prefix(shrinking ? 4 : 8))
    }

    /// What grew, shrank or went untouched in the folder you're in, as on the ring. The whole disk's list comes with its map.
    /// A folder's is worked out here, and quickly, because only what changed by 100 MB or more is looked into.
    func refreshChangeRows(wholeDisk: [ChangeRow]? = nil) {
        // A map made for an earlier scan numbers things differently, so its rows wait for the map of this one.
        guard let tree, let changes, changesScanID == tree.scanID else { return }
        changesListedInFull = []
        changeRows = focus == 0 ? (wholeDisk ?? changes.rows(tree: tree, rules: rules)) : changes.rows(tree: tree, rules: rules, under: focus)
        changeShrank = changes.usesHistory ? changes.rows(tree: tree, rules: rules, shrinking: true, under: focus) : []
    }
}
