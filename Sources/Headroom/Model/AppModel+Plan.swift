import AppKit
import SwiftUI

/// Another path holding the same files as something planned.
struct OtherCopy: Equatable {
    /// By path, so it means the same thing whichever map is on screen.
    var paths: [String]
    var bytes: UInt64
    var title: String
}

extension AppModel {
    // MARK: Keeping the plan

    func loadPlan() {
        // What you've selected is written down under its real names, and it's still yours when you start the app normally.
        guard !HiddenNames.isOn else { return }
        // A scripted check starts from nothing selected, so a selection one run left can never be cleaned by the next.
        guard ScriptRunner.path == nil else { return }
        let file = PlanStore.load()
        plan = file.list
        lastPlanItems = file.lastItems
        let waiting = file.cleaned.filter { FileManager.default.fileExists(atPath: $0.inTrash) }
        let oldTrash = (file.oldTrashItems ?? []).filter { FileManager.default.fileExists(atPath: $0) }
        if !waiting.isEmpty || !oldTrash.isEmpty {
            // What was already in the Trash counts only while some of it is still there.
            let oldBytes = oldTrash.isEmpty ? 0 : file.oldTrashBytes
            afterClean = AfterClean(
                things: waiting, bytes: waiting.reduce(0) { $0 &+ $1.bytes } &+ oldBytes, includesOldTrash: !oldTrash.isEmpty,
                oldTrashBytes: oldBytes, oldTrashItems: oldTrash, oldTrashIDs: file.oldTrashIDs ?? [:])
        }
    }

    func savePlan() {
        guard !HiddenNames.isOn else { return }
        var file = PlanFile(list: plan, lastItems: lastPlanItems)
        // While it's being emptied too. What has already gone is left out when this is read back, because it's no longer
        // in the Trash.
        if let afterClean, afterClean.state == .waiting || afterClean.isEmptying {
            file.cleaned = afterClean.things
            file.oldTrashItems = afterClean.oldTrashItems
            file.oldTrashIDs = afterClean.oldTrashIDs
            file.oldTrashBytes = afterClean.oldTrashBytes
        }
        // Whatever has already gone to the Trash in a clean that's still running is on record too, whatever happens next.
        file.cleaned += pendingCleaned
        PlanStore.save(file) { [weak self] _ in
            self?.showTip(UIText.Messages.couldntSaveSelection, for: 8)
        }
    }

    /// Finds what the plan means in the tree on screen. A thing on another disk simply isn't on this ring.
    /// For a map that's new or has changed: nothing remembered from the one before is kept.
    func resolvePlanSynchronously(in tree: DiskTree) {
        planPlaces = PlanPlaces()
        planNumbers.after = nil
        resolvePlanNodes(in: tree)
        refreshPlanNumbers()
    }

    /// A node's path as the plan keeps it.
    func planPath(_ node: UInt32, in tree: DiskTree) -> String? {
        guard let path = tree.path(node).map(PathMath.visible) else { return nil }
        planPlaces.remember(node, at: path)
        return path
    }

    /// Things are leaving the disk or coming back to it: a clean or a Send to Trash, emptying the Trash, or putting a clean
    /// back. Nothing else may change the map or the list meanwhile, and quitting waits for it.
    var isCleaning: Bool { cleanProgress != nil || afterClean?.isEmptying == true || isPuttingBack || driveJob?.isRunning == true }

    /// Whether the plan may be changed now. Nothing changes while things are on their way out, and whoever tried is told so:
    /// this is for the moment of a click, never for a view to read while it draws.
    func mayEditPlan() -> Bool {
        guard !isCleaning else {
            showTip(UIText.Messages.stillCleaning)
            return false
        }
        return true
    }

    private func isCurrent(_ tree: DiskTree) -> Bool { winsScanID == tree.scanID }

    private func resolvePlanNodes(in tree: DiskTree) {
        var places = planPlaces
        places.resolve(plan.items, in: tree)
        planPlaces = places
        planVersion &+= 1
    }

    /// Whether a node goes at the next clean. Made once for the plan, the map and the Trash as they are, and kept until one
    /// of them changes: views ask this for every row they draw.
    func plannedTest() -> RingLayout.Marker {
        if let planner { return planner }
        // What's in the Trash goes when it's emptied, so it stays striped until then.
        var waitingTrash: NodeSet?
        if let afterClean, afterClean.state == .waiting, let tree, let trash = trashNode(in: tree) { waitingTrash = NodeSet([trash], in: tree) }
        let made: RingLayout.Marker
        if let set = planPlaces.set {
            let back = planPlaces.back
            made = { node in (set.contains(node) && !(back?.contains(node) ?? false)) || (waitingTrash?.contains(node) ?? false) }
        } else if let waitingTrash {
            made = { node in waitingTrash.contains(node) }
        } else {
            made = { _ in false }
        }
        planner = made
        return made
    }

    func isPlanned(_ node: UInt32) -> Bool {
        // Read so a view that asks is drawn again when the answer could change: the sets behind it aren't observed, and it's
        // made from the plan, the map and what's waiting in the Trash. This is the one place that has to know that.
        _ = planVersion
        _ = treeVersion
        _ = afterClean
        return plannedTest()(node)
    }

    /// Whether it can be ticked for Free Up: anything with a place on the disk. What's part of macOS can't.
    func canPlan(_ node: UInt32) -> Bool { node != 0 && tree?.path(node) != nil }

    /// The colour it's ticked in: its box's, when it's a suggestion, otherwise the colour of what's picked by hand.
    func planColour(of node: UInt32) -> Color {
        if let at = rowOfNode[node], at < shownRows.count, let colour = rowColours[shownRows[at].id] { return colour.swiftUI }
        return Palette.Box.hand.swiftUI
    }

    // MARK: Changing the plan

    private func item(for row: WinRow, in tree: DiskTree) -> PlanItem {
        let paths = row.nodes.compactMap { planPath($0, in: tree) } + row.extraPaths.map(PathMath.visible)
        return PlanItem(
            id: row.id, title: row.title, note: row.subtitle, tierRaw: row.tier.rawValue, paths: paths, step: row.step, bundleID: row.bundleID,
            lastKnownBytes: row.bytes, diskID: paths.first.flatMap(Cleaner.diskID))
    }

    /// Takes a row out of the plan, and whatever only made sense with it.
    private func takeOut(row: WinRow, in tree: DiskTree) {
        for path in row.nodes.compactMap({ planPath($0, in: tree) }) + row.extraPaths.map(PathMath.visible) {
            plan.takeBack(path)
        }
        plan.items.removeAll { $0.id == PlanItem.dataID(of: row.id) || $0.id == PlanItem.otherCopyID(of: row.id) }
    }

    /// Everything that follows a change to the list: the ring, the numbers, and the checks if you're looking at them.
    func planChanged() {
        planVersion &+= 1
        takeOffBackupWhatFreeUpHas()
        guard let tree else { return }
        // What's no longer planned has nothing left to say about the last clean.
        cleanFailures = cleanFailures.filter { plan.item($0.key) != nil }
        resolvePlanNodes(in: tree)
        refreshShownRows()
        savePlan()
        refreshPlanNumbers()
        // What's under the pointer now says something different.
        refreshRing(.live, repoint: true)
    }

    /// Where everything planned is on the real map. A picture drawn from it, both disks or with ghosts, has places of its own.
    var workPlaces: PlanPlaces {
        guard let real = workTree, tree !== real else { return planPlaces }
        var places = PlanPlaces()
        places.resolve(plan.items, in: real)
        return places
    }

    /// What the plan frees, by the real map: a picture of both disks holds only the folder it was drawn for.
    func refreshPlanNumbers() {
        guard let tree = workTree else { return }
        effectGeneration += 1
        let generation = effectGeneration
        let places = workPlaces
        let byItem = places.nodes
        let tops = byItem.values.flatMap { $0 }
        let excluded = places.excluded
        let loose = places.loose
        guard !tops.isEmpty || !loose.isEmpty else {
            planNumbers = PlanNumbers()
            checks = [:]
            return
        }
        Task.detached(priority: .userInitiated) {
            let effect = Accounting.effect(of: tops, except: excluded, in: tree)
            let after = AfterPlan(tree: tree, ids: tops, excluded: excluded, effect: effect)
            var perItem: [String: UInt64] = [:]
            // Something on another disk isn't on this map, so what's known about it stays as it was when it was planned.
            for (id, nodes) in byItem where !nodes.isEmpty {
                perItem[id] = nodes.reduce(UInt64(0)) { $0 &+ (effect.perTop[$1] ?? 0) }
            }
            // What's too small for the map is measured where it is.
            var looseTotal: UInt64 = 0
            for (id, paths) in loose {
                let bytes = paths.reduce(UInt64(0)) { sum, path in
                    let size = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize
                    return sum &+ UInt64(size ?? 0)
                }
                perItem[id, default: 0] &+= bytes
                looseTotal &+= bytes
            }
            let total = effect.total &+ looseTotal
            let byItemNow = perItem
            await MainActor.run {
                guard self.effectGeneration == generation, self.workTree === tree else { return }
                // A few leftover kilobytes in a folder aren't space anyone gets back.
                self.planNumbers = PlanNumbers(
                    total: total < 1_000_000 ? 0 : total, byItem: byItemNow.mapValues { $0 < 1_000_000 ? 0 : $0 }, after: after)
                // The checks say what you'd get back, so they follow these numbers.
                self.checkSoon()
            }
        }
    }

    /// Looks at everything that's ticked as soon as the ticking stops, so what needs a look shows before you press Clean.
    private func checkSoon() {
        guard mode == .freeUp, !isCleaning else { return }
        checkTask?.cancel()
        checkTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard let self, !Task.isCancelled else { return }
            self.runChecks()
        }
    }

    func toggle(_ row: WinRow) {
        guard let tree, row.isPlannable, isCurrent(tree), mayEditPlan() else { return }
        setPlanned(row, rowStates[row.id] != .all, in: tree)
        planChanged()
    }

    /// One tick for a whole box. A second click takes everything out of it, whatever you'd ticked inside.
    func toggle(_ box: Box) {
        // A shortlist is for picking from: nothing takes all of it at once.
        guard let tree, isCurrent(tree), mayEditPlan(), !box.isShortlist else { return }
        let wanted = box.rowsATickTakes.filter(\.isPlannable)
        let on = wanted.contains { rowStates[$0.id] != .all }
        // Ticking takes what isn't ticked yet. Unticking takes everything, also what a tick wouldn't have taken.
        let rows = on ? wanted.filter { rowStates[$0.id] != .all } : box.rows.filter(\.isPlannable)
        for row in rows { setPlanned(row, on, in: tree) }
        planChanged()
    }

    // MARK: Recommended

    /// What Select recommended would still tick in the picture on screen: caches not in use, and junk.
    var recommendedLeft: [WinRow] { boxes.flatMap(\.recommended).filter { rowStates[$0.id] != .all && !recommendedInUse.contains($0.id) } }

    /// Who has what open is looked up first, which takes about 20 ms: what's in use isn't ticked only to be held back.
    func selectRecommended() {
        guard let tree, isCurrent(tree), mayEditPlan() else { return }
        let rows = recommendedLeft
        pointAtRecommended(false)
        let items = rows.map { item(for: $0, in: tree) }, apps = runningApps()
        Task { [weak self] in
            let busy = await Task.detached(priority: .userInitiated) { PlanChecks.inUse(items, runningApps: apps) }.value
            guard let self, self.tree === tree, self.isCurrent(tree), !self.isCleaning else { return }
            self.recommendedInUse.formUnion(busy)
            Motion.animate(.snappy(duration: 0.2)) {
                for row in rows where !busy.contains(row.id) { self.setPlanned(row, true, in: tree) }
                self.planChanged()
            }
            if !busy.isEmpty { self.showTip(UIText.Messages.skippedInUse(busy.count)) }
        }
    }

    /// Pointing at the button shows what it would take before you press it: its boxes light in the list, its files on the
    /// ring, and the free space grows by that much.
    func pointAtRecommended(_ on: Bool) {
        guard tree != nil else { return }
        recommendedHot = on
        guard on else {
            stopPointing(at: Self.recommendedID)
            return
        }
        pointingTask?.cancel()
        let rows = recommendedLeft
        let bytes = rows.reduce(UInt64(0)) { $0 &+ $1.aTickFrees }
        let lit = rows.flatMap(\.nodes)
        pointing = Pointing(id: Self.recommendedID, title: UIText.Middle.recommended, bytes: bytes, color: Palette.Box.quick, lit: lit)
        panelLight.take(lit)
        highlight(nodes: lit)
    }

    private static let recommendedID = "recommended"

    private func setPlanned(_ row: WinRow, _ on: Bool, in tree: DiskTree) {
        // A group is one tick for many decisions, each of which stays its own line in the plan.
        for part in row.parts.isEmpty ? [row] : row.parts {
            if on {
                plan.add(item(for: part, in: tree))
                // A torrent's copy of the same files goes with it, or nothing comes back. One that may still be sharing stays until you say.
                if part.otherCopiesIsTorrent, part.otherCopiesCaution == nil, let copy = otherCopyItem(of: part, in: tree) { plan.add(copy) }
            } else {
                takeOut(row: part, in: tree)
            }
        }
    }

    /// Everything in this box that's ticked, with the other copies of its files too. That's what brings the space back.
    func includeOtherCopies(of box: Box) {
        guard let tree, isCurrent(tree), mayEditPlan() else { return }
        for row in box.rows where (rowStates[row.id] ?? .none) != .none {
            if let copy = otherCopyItem(of: row, in: tree) { plan.add(copy) }
        }
        planChanged()
    }

    /// What the checks found for a planned thing, less what its row already says: a row that offers to include the other
    /// copy of its files has said that selecting it alone frees nothing.
    func problemsToShow(for item: PlanItem) -> [CheckProblem] {
        let problems = checks[item.id]?.problems ?? []
        guard rowsOfferingOtherCopies.contains(item.id) else { return problems }
        return problems.filter { if case .noGain = $0 { return false } else { return true } }
    }

    private func otherCopyItem(of row: WinRow, in tree: DiskTree) -> PlanItem? {
        let paths = row.otherCopies.compactMap { planPath($0, in: tree) }
        guard !paths.isEmpty else { return nil }
        let places = paths.map(DiskTree.friendly).joined(separator: ", ")
        return PlanItem(
            id: PlanItem.otherCopyID(of: row.id), title: UIText.Inspector.FreeUp.otherCopyOf(row.title),
            note: row.otherCopiesCaution.map { $0 + " " + places } ?? places, tierRaw: Tier.yourCall.rawValue, paths: paths,
            lastKnownBytes: row.paperBytes, diskID: paths.first.flatMap(Cleaner.diskID))
    }

    /// A click on the ring: this too. A second click takes it back.
    func togglePiece(_ node: UInt32) {
        guard let tree, mayEditPlan() else { return }
        if tree.isGhost(node) {
            showTip(UIText.Messages.alreadyMoved)
            return
        }
        guard let path = planPath(node, in: tree) else {
            let cantLook = tree.nodes[Int(node)].has(NodeFlag.hidden) || tree.nodes[Int(node)].has(NodeFlag.locked)
            showTip(cantLook ? UIText.Messages.headroomCantReadThis : UIText.Messages.isPartOfMacOS(displayName(node)))
            return
        }
        let row = isCurrent(tree) ? rowOfNode[node].flatMap { $0 < shownRows.count ? shownRows[$0] : nil } : nil
        if isPlanned(node) {
            // The whole of a suggestion comes out as one, with whatever goes with it.
            if let row, row.nodes.count == 1 || row.action == .uninstall || row.action == .emptyTrash {
                toggle(row)
                return
            }
            plan.takeBack(path)
            planChanged()
            return
        }
        // Something you'd taken back from a planned folder comes back with it.
        if plan.excludes(path) {
            plan.restoreExcluded(path)
            planChanged()
            return
        }
        if let row {
            guard row.isPlannable else {
                showTip(row.subtitle.isEmpty ? UIText.Messages.cantSelectHere(row.title) : row.subtitle)
                return
            }
            if row.action == .emptyTrash || row.action == .uninstall || row.nodes.count == 1 {
                toggle(row)
                return
            }
            var part = item(for: row, in: tree)
            part.paths = [path]
            plan.add(part)
            planChanged()
            return
        }
        guard Safety.canTrash(path) else {
            showTip(UIText.Messages.isProtected(displayName(node)))
            return
        }
        plan.add(handPickedItem(node, at: path, in: tree))
        planChanged()
    }

    /// Something picked by hand on the map, as the plan keeps it.
    private func handPickedItem(_ node: UInt32, at path: String, in tree: DiskTree, step: PlanStep = .trash) -> PlanItem {
        PlanItem(
            id: PlanItem.id(pickedByHand: path), title: displayName(node), note: tree.friendlyPath(node), tierRaw: Tier.yourCall.rawValue,
            paths: [path],
            step: step, byHand: true, lastKnownBytes: tree.totals[Int(node)], diskID: Cleaner.diskID(of: path))
    }

    /// A tick on one file in a row that's too small to be on the map, such as one screenshot of many.
    func togglePath(_ path: String, of row: WinRow) {
        guard let tree, mayEditPlan() else { return }
        let path = PathMath.visible(path)
        if plan.covers(path) {
            plan.takeBack(path)
        } else if plan.excludes(path) {
            plan.restoreExcluded(path)
        } else {
            guard Safety.canTrash(path) else { return }
            var part = item(for: row, in: tree)
            part.paths = [path]
            plan.add(part)
        }
        planChanged()
    }

    func showTip(_ text: String, for seconds: Double = 3.2, offeringUndo: Bool = false) {
        tip = text
        tipOffersUndo = offeringUndo
        tipTask?.cancel()
        tipTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.tip = nil
        }
    }

    /// Take it out of the plan and stop suggesting it.
    func keep(_ row: WinRow) {
        guard mayEditPlan() else { return }
        for part in row.parts { plan.remove(part.id) }
        plan.keep(row.id, title: row.title)
        afterKeeping()
    }

    func keep(item: PlanItem) {
        guard mayEditPlan() else { return }
        plan.keep(item.id, title: item.title)
        afterKeeping()
    }

    func stopKeeping(_ id: String) {
        guard mayEditPlan() else { return }
        plan.stopKeeping(id)
        afterKeeping()
    }

    private func afterKeeping() {
        guard let tree else { return }
        cleanFailures = cleanFailures.filter { plan.item($0.key) != nil }
        reclaim = Self.reclaimMap(tree: tree, suggestions, kept: plan.kept)
        resolvePlanNodes(in: tree)
        refreshShownRows()
        savePlan()
        refreshPlanNumbers()
        refreshRing(.live)
    }

    func clearPlan() {
        guard mayEditPlan() else { return }
        clearedItems = plan.items
        plan.items = []
        planChanged()
    }

    func restoreCleared() {
        guard mayEditPlan() else { return }
        for item in clearedItems { plan.add(item) }
        clearedItems = []
        planChanged()
    }

    func setStep(_ step: PlanStep, for id: String) {
        guard mayEditPlan(), let at = plan.items.firstIndex(where: { $0.id == id }) else { return }
        plan.items[at].step = step
        planChanged()
    }

    func acceptChange(for id: String) { accept(\.acceptedChange, for: id) }

    func acceptInUse(for id: String) { accept(\.acceptedInUseAt, for: id) }

    /// You said it can go as it is now: the checks look again.
    private func accept(_ field: WritableKeyPath<PlanItem, Date?>, for id: String) {
        guard let at = plan.items.firstIndex(where: { $0.id == id }) else { return }
        plan.items[at][keyPath: field] = Date()
        savePlan()
        runChecks()
    }

    func quit(bundleID: String) {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        for app in apps { app.terminate() }
        Task { [weak self] in
            // Up to six seconds for them to finish quitting.
            var waited = 0
            while waited < 40, apps.contains(where: { !$0.isTerminated }) {
                try? await Task.sleep(for: .milliseconds(150))
                waited += 1
            }
            self?.runChecks()
        }
    }

    func alsoPlanOtherCopy(for item: PlanItem) {
        guard let other = otherCopies[item.id], mayEditPlan() else { return }
        plan.add(
            PlanItem(
                id: PlanItem.otherCopyID(of: item.id), title: UIText.Inspector.FreeUp.otherCopyOf(item.title), note: other.title,
                tierRaw: Tier.yourCall.rawValue,
                paths: other.paths, lastKnownBytes: other.bytes,
                diskID: other.paths.first.flatMap(Cleaner.diskID)))
        planChanged()
    }

    /// A disk something could be moved to. It may not be plugged in right now, in which case the move waits for it.
    struct DiskChoice: Hashable {
        var name: String
        var mountPath: String
        var isPluggedIn: Bool
    }

    /// The disks plugged in now are offered as places to move to when they're away as well.
    func rememberDisks() {
        let names = Set(volumes.filter { !$0.isBoot }.map(\.name))
        if !names.isSubset(of: facts.knownDisks) { facts.knownDisks = names.union(facts.knownDisks).sorted() }
        let volumes = volumes
        Task.detached(priority: .utility) { KnownDisks.note(volumes) }
    }

    /// Takes the disks that aren't connected off the lists of places to move to, until they're connected again.
    func forgetDisksAway() {
        let away = Set(facts.knownDisks).subtracting(volumes.map(\.name))
        guard !away.isEmpty, !HiddenNames.isOn else { return }
        facts.knownDisks.removeAll(where: away.contains)
        Task.detached(priority: .utility) { KnownDisks.forget(away) }
    }

    /// The disks something could move to: any but the one it's on, those connected now first.
    func otherDisks(for path: String) -> [DiskChoice] {
        guard !HiddenNames.isOn else { return [] }
        let here = PathMath.mount(of: PathMath.visible(path))
        var out = volumes.filter { $0.mountPath != here && $0.mountPath != "/" }.map {
            DiskChoice(name: $0.name, mountPath: $0.mountPath, isPluggedIn: true)
        }
        for name in facts.knownDisks
        where "/Volumes/" + name != here && !out.contains(where: { $0.name == name }) && !volumes.contains(where: { $0.name == name }) {
            out.append(DiskChoice(name: name, mountPath: "/Volumes/" + name, isPluggedIn: false))
        }
        return out
    }

    /// Where something would go on another disk: the matching folder, if that disk is set up the same way.
    private func moveFolder(for path: String, to disk: DiskChoice) -> String {
        let visible = PathMath.visible(path)
        let parent = (visible as NSString).deletingLastPathComponent
        for root in facts.plexRoots where PathMath.isInside(parent, root) {
            let last = (root as NSString).lastPathComponent
            if let match = facts.plexRoots.first(where: { $0.hasPrefix(disk.mountPath + "/") && ($0 as NSString).lastPathComponent == last }) {
                return match + parent.dropFirst(root.count)
            }
        }
        // The same place, relative to the top of wherever it is now.
        let home = NSHomeDirectory()
        if PathMath.isInside(parent, home) { return disk.mountPath + parent.dropFirst(home.count) }
        let mount = PathMath.mount(of: visible)
        return disk.mountPath + (mount == "/" ? parent : String(parent.dropFirst(mount.count)))
    }

    /// A move is one thing going to one place, so it needs one path.
    func planMove(_ row: WinRow, to disk: DiskChoice) {
        guard let tree, isCurrent(tree), mayEditPlan(), row.nodes.count == 1 else { return }
        var planned = item(for: row, in: tree)
        guard let first = planned.paths.first else { return }
        planned.step = .move(folder: moveFolder(for: first, to: disk))
        plan.items.removeAll { $0.id == planned.id }
        plan.add(planned)
        planChanged()
    }

    func planMove(node: UInt32, to disk: DiskChoice) {
        guard let tree, mayEditPlan(), let path = planPath(node, in: tree) else { return }
        if isCurrent(tree), let at = rowOfNode[node], at < shownRows.count, shownRows[at].nodes.count == 1 {
            planMove(shownRows[at], to: disk)
            return
        }
        let folder = moveFolder(for: path, to: disk)
        if let existing = plan.items.first(where: { $0.paths == [path] }) {
            setStep(.move(folder: folder), for: existing.id)
            return
        }
        plan.add(handPickedItem(node, at: path, in: tree, step: .move(folder: folder)))
        planChanged()
    }

    /// The other copy of something has its own tick, because taking it costs something of its own.
    func toggleOtherCopies(of row: WinRow) {
        guard let tree, isCurrent(tree), mayEditPlan() else { return }
        let paths = row.otherCopies.compactMap { planPath($0, in: tree) }
        if let first = paths.first, plan.covers(first) {
            plan.items.removeAll { $0.id == PlanItem.otherCopyID(of: row.id) }
        } else if let copy = otherCopyItem(of: row, in: tree) {
            plan.add(copy)
        }
        planChanged()
    }

    /// The extra that's yours to choose, such as an app's data.
    func toggleAlso(of row: WinRow) {
        guard let tree, isCurrent(tree), mayEditPlan() else { return }
        let paths = row.alsoNodes.compactMap { planPath($0, in: tree) }
        if let first = paths.first, plan.covers(first) {
            plan.items.removeAll { $0.id == PlanItem.dataID(of: row.id) }
        } else {
            plan.add(
                PlanItem(
                    id: PlanItem.dataID(of: row.id), title: UIText.Inspector.FreeUp.dataOf(row.title),
                    note: paths.map(DiskTree.friendly).joined(separator: ", "),
                    tierRaw: Tier.yourCall.rawValue, paths: paths,
                    step: row.step == .uninstall ? .uninstall : .trash, bundleID: row.bundleID,
                    lastKnownBytes: row.alsoNodes.reduce(0) { $0 &+ tree.totals[Int($1)] },
                    diskID: paths.first.flatMap(Cleaner.diskID)))
        }
        planChanged()
    }
}
