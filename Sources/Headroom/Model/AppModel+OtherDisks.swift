import Foundation

extension AppModel {
    /// A disk is tried once per round. An unreadable disk or a full cache directory must never turn into
    /// an endless loop of scans, and a new drive on the old mount path is a new candidate.
    nonisolated static func nextDisk(
        in volumes: [VolumeFacts], current: String?, attempted: [VolumeFacts], stale: (VolumeFacts) -> Bool
    ) -> VolumeFacts? {
        volumes.first { disk in
            disk.mountPath != current && !disk.isBoot && !attempted.contains(where: { $0.isSameVolume(as: disk) }) && stale(disk)
        }
    }

    /// Reads another disk in the background so cross-disk suggestions work without opening it.
    func readOtherDisksQuietly(skipping attempted: [VolumeFacts] = []) {
        guard hasFullAccess, scanState.otherDisk == nil, ScriptRunner.path == nil else { return }
        guard let disk = Self.nextDisk(in: volumes, current: volume?.mountPath, attempted: attempted, stale: { DiskIndex.age(of: $0) > 86_400 })
        else { return }
        let rules = self.rules
        scanState.otherDisk = Task.detached(priority: .utility) { [weak self] in
            let scan = DiskScan(facts: disk, rules: rules, fullAccess: true)
            let saved = await withTaskCancellationHandler {
                guard !Task.isCancelled else { return false }
                scan.run(mode: .quiet)
                guard !Task.isCancelled, !scan.scanner.wasCancelled, disk.isStillMounted else { return false }
                return DiskIndex.save(scan.tree)
            } onCancel: {
                scan.scanner.cancel()
            }
            await self?.finishedIndexing(saved: saved, attempted: attempted + [disk])
        }
    }

    private func finishedIndexing(saved: Bool, attempted: [VolumeFacts]) {
        scanState.otherDisk = nil
        guard hasFullAccess else { return }
        if saved, let tree { gatherFacts(for: tree, afresh: true) }
        readOtherDisksQuietly(skipping: attempted)
    }
}
