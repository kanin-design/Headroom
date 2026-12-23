import AppKit

/// Looking at everything planned as it is on the disk right now, before anything is allowed to go.
extension AppModel {
    // MARK: Checks

    /// Looks at everything planned as it is now. Nothing changes. `fresh` is for when you asked, or came back: while you're
    /// ticking things, what was seen a moment ago will do.
    func runChecks(fresh: Bool = false) {
        // Checking reads the planned things, and nothing is read without Full Disk Access. A clean checks for itself.
        guard !isCleaning, let tree = workTree, hasFullAccess else { return }
        checkRun?.cancel()
        checkGeneration += 1
        let generation = checkGeneration
        isChecking = true
        let items = plan.items
        let bytes = planNumbers.byItem
        let apps = runningApps()
        let byItem = workPlaces.nodes
        let fullAccess = hasFullAccess
        checkRun = Task.detached(priority: .userInitiated) {
            var others: [String: OtherCopy] = [:]
            for item in items {
                if Task.isCancelled { return }
                guard let nodes = byItem[item.id], !nodes.isEmpty, !item.isEmptyTrash, !tree.links.isEmpty else { continue }
                let found = Accounting.otherCopies(of: nodes, in: tree)
                if let first = found.folders.first, found.bytes > 1_000_000 {
                    others[item.id] = OtherCopy(
                        paths: found.folders.compactMap { tree.path($0).map(PathMath.visible) }, bytes: found.bytes, title: tree.friendlyPath(first))
                }
            }
            let othersNow = others
            let result = PlanChecks.run(
                items: items, trueBytes: bytes, otherCopy: othersNow.mapValues { (title: $0.title, bytes: $0.bytes) }, runningApps: apps,
                fullAccess: fullAccess, fresh: fresh)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                // A newer check has taken over, or a clean that has already ended this one.
                guard self.checkGeneration == generation else { return }
                self.isChecking = false
                guard self.workTree === tree else { return }
                self.checks = Self.adding(self.cleanFailures, to: result)
                self.otherCopies = othersNow
                self.dropWhatsGone()
            }
        }
    }

    /// What was deleted outside Headroom isn't kept on the list as "Not found": it has already gone. The checks only call
    /// something gone when its disk is plugged in.
    func dropWhatsGone() {
        let suspects = checks.compactMap { $0.value.isGone || $0.value.isPartlyGone ? $0.key : nil }
        guard !suspects.isEmpty else { return }
        let changed = plan.dropGone(suspects) { !PathMath.isGone($0) }
        guard !changed.isEmpty else { return }
        for id in changed {
            if plan.item(id) == nil {
                checks[id] = nil
            } else {
                checks[id]?.problems.removeAll { if case .someGone = $0 { true } else { false } }
            }
        }
        planChanged()
    }

    /// No more looking: a clean is about to look once more, itself, as the first thing it does.
    func stopChecks() {
        checkTask?.cancel()
        checkRun?.cancel()
        checkGeneration &+= 1
        isChecking = false
    }

    var readyItems: [PlanItem] { plan.items.filter { checks[$0.id]?.canGo ?? true } }
    var heldBackItems: [PlanItem] { plan.items.filter { !(checks[$0.id]?.canGo ?? true) } }

    /// What a clean would free now: everything selected, less what the checks hold back. The numbers are worked out a moment
    /// after something is selected; until then, as it was when it was selected, never 0 B.
    var cleanFrees: UInt64 {
        let ready = readyItems
        return ready.count == plan.count && !planNumbers.byItem.isEmpty ? planNumbers.total : bytes(of: ready)
    }

    /// What these free, as last worked out, or for what isn't on this map, as they were when they were selected.
    func bytes(of items: [PlanItem]) -> UInt64 {
        items.reduce(0) { $0 &+ (planNumbers.byItem[$1.id] ?? $1.lastKnownBytes) }
    }

    /// What the last clean couldn't move stays on the list with the reason, until you say try again.
    nonisolated static func adding(_ failures: [String: CheckProblem], to checks: [String: ItemCheck]) -> [String: ItemCheck] {
        var out = checks
        for (id, problem) in failures where out[id] != nil { out[id]?.problems.append(problem) }
        return out
    }

    func tryAgain(_ item: PlanItem) {
        cleanFailures[item.id] = nil
        message = nil
        runChecks(fresh: true)
    }
}
