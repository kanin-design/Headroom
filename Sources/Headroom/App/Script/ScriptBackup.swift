import AppKit
import Foundation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

extension ScriptRunner {
    /// Backup: the drives, its list, a move or copy and what it did, ghosts, and the moved files. Moves only ever happen
    /// between the two test disks: see `Cleaner.mayAct`.
    enum BackupStep: String, CaseIterable {
        case drives, litdump, locations, backupfolder, backupdrive, backupselect, backupdeselect, backupcandidates, backupmove, backupcopy,
            backupwait, backupstate, driveside, drivepick, hoverpiece, labelsdump, openpiece, selectonlymac, backupactions, drivecopy, drivecheck,
            drivedelete, ghosts, bringback, verifymoved, deletelast, undomove, notes, removemoved
    }

    static func runBackupStep(_ command: BackupStep, _ argument: String, _ model: AppModel) async {
        func notes(_ which: String) -> [MovedNote] {
            which.isEmpty || which == "all" ? model.movedNotes : model.movedNotes.filter { $0.originalPath == which || $0.name == which }
        }
        switch command {
        case .drives:
            model.refreshDrives()
            for drive in model.drives {
                print(
                    "drive \(drive.name) at \(drive.mountPath): \(drive.fileSystemTitle), \(formatBytes(drive.free)) free\(drive.isReadOnly ? ", read-only" : "")\(model.whyNotDestination(drive).map { ", not for Backup: \($0)" } ?? "")"
                )
            }
        case .litdump:
            // litdump: every piece lit now, and how: pointed at, lit whole, or on the way out.
            guard let tree = model.tree else { return }
            let pieces = model.engine.layout.pieces, emphasis = model.engine.emphasis, shares = model.engine.tintShares
            // When only some of what's lit takes the tint, those are marked.
            let some = shares.contains { $0 < 0.5 }
            for (i, e) in emphasis.enumerated() where e > 0.5 && i < pieces.count {
                let p = pieces[i]
                let how = e > 1.5 ? "pointed" : e > 0.9 ? "whole" : "way out"
                print(
                    "  lit \(how) \(p.isSmaller ? "smaller items in " : "")\(tree.friendlyPath(p.node))\(some && shares[i] > 0.5 ? " (coloured)" : "")"
                )
            }
        case .locations:
            // The right capsule's list as it shows it: the locations used, a divider, the other drives.
            model.refreshDrives()
            for place in model.usedLocations {
                let current = model.backup.destination?.isSame(as: place) == true ? " (current)" : ""
                print(
                    "used \(place.title) at \(place.root)\(place.drive.isConnected ? "" : ", not connected")\(current)\(place.drive.isNetwork ? ", network" : "")"
                )
            }
            print("---")
            for drive in model.otherDrives {
                print("other \(drive.name)\(model.whyNotDestination(drive).map { ", \($0)" } ?? "")")
            }
        case .backupfolder:
            // backupfolder path: a folder chosen in Choose Folder….
            print(
                "backupfolder \(argument): \(model.chooseDestination(folder: argument) ?? "now \(model.backup.destination?.title ?? "nothing") at \(model.backup.destination?.root ?? "")")"
            )
        case .backupdrive:
            model.refreshDrives()
            guard let drive = model.drives.first(where: { $0.name == argument || $0.mountPath == argument }) else {
                print("backupdrive: no drive \(argument)"); return
            }
            model.chooseDestination(drive)
            print("backupdrive: \(model.backup.destination?.title ?? "not chosen")")
        case .backupselect:
            // backupselect path, or backupselect path by Agent Name: as that agent selecting it.
            let parts = argument.components(separatedBy: " by ")
            let agent = parts.count > 1 ? parts.dropFirst().joined(separator: " by ") : nil
            for pick in model.selectForBackup([parts[0]], agent: agent, reason: agent.map { _ in "Finished render, a copy is in Films" }) {
                print("backupselect \(pick.path): \(pick.outcome.text)")
            }
        case .backupdeselect:
            for pick in model.deselectForBackup([argument]) { print("backupdeselect \(pick.path): \(pick.outcome.text)") }
        case .backupcandidates:
            let tree = model.workTree
            for node in model.backupCandidates().prefix(20) {
                print("candidate \(tree?.friendlyPath(node) ?? "") \(formatBytes(tree?.totals[Int(node)] ?? 0))")
            }
        case .backupmove, .backupcopy:
            let ready = model.backupReady()
            print("\(command.rawValue): \(ready.problem ?? "\(ready.items.count) files, \(formatBytes(ready.items.reduce(0) { $0 &+ $1.bytes }))")")
            model.runBackup(copyOnly: command == .backupcopy)
        case .backupwait:
            let started = Date()
            while model.driveJob?.isRunning == true, Date().timeIntervalSince(started) < 120 { try? await Task.sleep(for: .milliseconds(100)) }
            guard let job = model.driveJob else { print("backupwait: no run"); return }
            print("backupwait: \(job.summary)")
            for entry in job.entries { print("  \(entry.title): \(entry.step)") }
        case .backupstate:
            print(
                "backup: to \(model.backup.destination?.title ?? "nothing") (\(model.destinationDrive == nil ? "not connected" : "connected")), \(model.backup.items.count) selected, \(formatBytes(model.backupBytes)); Free Up has \(model.plan.count)"
            )
            for item in model.backup.items { print("  selected \(item.path) \(formatBytes(item.bytes))\(item.agent.map { " by \($0)" } ?? "")") }
            let summary = model.backupSummary()
            print(
                "  summary: \(summary.files) files, \(formatBytes(summary.bytes)), frees \(formatBytes(summary.frees)), \(summary.freesNothing.count) free nothing"
            )
            for note in model.movedNotes {
                print(
                    "  moved \(note.originalPath) → \(note.driveName):\(note.drivePath) \(formatBytes(note.size)) \(note.hasNote ? "with its note" : "no note") \(model.drive(of: note) == nil ? "(not connected)" : "")"
                )
            }
            print(
                "  ghosts \(model.showGhosts ? "on" : "off"), on screen: \(model.tree?.ghosts.count ?? 0); ready: \(model.backupReady().problem ?? "yes")"
            )
        case .driveside:
            model.setShowDriveSide(argument != "off")
            let started = Date()
            // The two disks as they are now: a picture of where files went before doesn't count.
            let root = model.backup.destination?.root ?? ""
            while argument != "off", model.pair.map({ !$0.drivePath.hasPrefix(root) }) ?? true, Date().timeIntervalSince(started) < 20 {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let pair = model.pair else { print("driveside \(argument): not shown, focus \(model.focus)"); return }
            print("driveside: \(pair.macPath) beside \(pair.drivePath), \(pair.tree.count) nodes, on screen \(model.tree === pair.tree)")
            for place in PairPlace.allCases {
                if let c = pair.counts[place] { print("  \(place.title(drive: pair.driveName)): \(c.files) files, \(formatBytes(c.bytes))") }
            }
            let pieces = model.engine.layout.pieces
            for p in pieces where p.ring == 0 {
                print(
                    "  half \(pair.tree.name(p.node)) from \(String(format: "%.0f", p.a0 * 180 / .pi))° to \(String(format: "%.0f", p.a1 * 180 / .pi))°"
                )
            }
        case .drivepick:
            // drivepick name: picks a file on the drive's half, as a click on it does.
            guard let pair = model.pair,
                let node = pair.driveFiles.first(where: { pair.rel(of: $0).map { $0 == argument || $0.hasSuffix("/" + argument) } ?? false })
            else {
                print("drivepick \(argument): not on the drive's half"); return
            }
            model.toggleDriveFile(node, in: pair)
            print("drivepick: \(model.driveSelection.map { "\($0.title) (\($0.place))" }.joined(separator: ", "))")
        case .hoverpiece:
            // hoverpiece path: the pointer on that thing's piece, as moving it there would.
            guard let tree = model.tree, let node = resolve(argument, model), let index = model.engine.layout.piece(of: node) else {
                print("hoverpiece \(argument): no piece"); return
            }
            model.chart.point(at: model.engine.layout.pieces[index].node)
            let other = model.pair.flatMap { $0.tree === tree ? $0.counterpart(node) : nil }
            print("hoverpiece \(tree.name(node)): \(model.hover?.note ?? ""), other half \(other.map { tree.path($0) ?? tree.name($0) } ?? "none")")
        case .labelsdump:
            // labelsdump: the names around and on the ring, and the top ring's pieces.
            for p in model.engine.layout.pieces where p.ring == 0 {
                print(
                    String(
                        format: "  ring 0 %@ %.0f°-%.0f° r %.3f-%.3f", model.tree?.name(p.node) ?? "?", p.a0 * 180 / .pi, p.a1 * 180 / .pi, p.r0, p.r1
                    ))
            }
            for label in model.chart.labels { print("  label \(label.title) \(label.value) \(label.place)") }
        case .openpiece:
            // openpiece path: a click on that thing's piece.
            guard let tree = model.tree, let node = resolve(argument, model), let index = model.engine.layout.piece(of: node) else {
                print("openpiece \(argument): no piece"); return
            }
            model.click(piece: index)
            print("openpiece \(tree.name(node))")
        case .selectonlymac:
            model.selectOnlyOnMac()
            print("selectonlymac: \(model.backup.items.count) selected, \(model.tip ?? "")")
        case .backupactions:
            for action in model.backupActions { print("  action \(action.title): \(action.detail)\(action.blocked.map { " (\($0))" } ?? "")") }
            if let pair = model.pair { print("  pair online \(pair.online), read \(pair.readAt.map { "\($0)" } ?? "never")") }
        case .drivecopy:
            model.copyToMac(model.driveSelection)
        case .drivecheck:
            model.checkOnDrive(model.driveSelection)
        case .drivedelete:
            // As the panel's Delete does once it's been confirmed.
            model.deleteFromDrive(model.driveSelection)
        case .ghosts:
            model.setShowGhosts(argument != "off")
            try? await Task.sleep(for: .milliseconds(400))
            print("ghosts \(argument): \(model.tree?.ghosts.count ?? 0) drawn, real map kept: \(model.bareTree != nil)")
        case .bringback:
            model.bringBack(notes(argument))
        case .verifymoved:
            model.verifyMoved(notes(argument))
        case .deletelast:
            // The confirmation is the user's in the app. A scripted check only ever reaches its own test disks.
            model.deleteLastCopy(notes(argument))
        case .undomove:
            // What ⌘Z does after a move.
            model.undoCommand()
        case .notes:
            // notes off|on: View › Leave Notes for Moved Files, its question answered with Remove. notes ask leaves the question
            // up, for a picture, and notes cancel answers it with Cancel. Nothing after it: how it's set.
            if argument == "ask" { model.setLeavesNotes(false) }
            if argument == "cancel" { model.asksRemoveNotes = false }
            if argument == "off" || argument == "on" {
                model.setLeavesNotes(argument == "on")
                if model.asksRemoveNotes {
                    print("notes off asks: \(UIText.Messages.removeNotesTitle(model.notesAskedAbout)) \(UIText.Messages.removeNotesMessage)")
                    model.asksRemoveNotes = false
                    model.removeNotes()
                }
                await model.notesTask?.value
            }
            print(
                "notes \(model.leavesNotes ? "on" : "off"): \(model.movedNotes.count) moved, \(model.movedNotes.filter(\.hasNote).count) with a note on the disk, \(model.noteFiles.count) as Headroom has it"
            )
        case .removemoved:
            // removemoved name: Remove from List, in a moved file's menu.
            for note in notes(argument) { model.removeFromMoved(note) }
            print("removemoved \(argument): \(model.movedNotes.count) moved now")
        }
    }
}
