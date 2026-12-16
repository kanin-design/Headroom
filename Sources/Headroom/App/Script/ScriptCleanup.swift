import AppKit
import Foundation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

extension ScriptRunner {
    /// The Copies view.
    enum CopiesStep: String, CaseIterable {
        case copyset, copies, copyrow, copyopen, copyopenrow, copyline, copykeep, copylink, copyact, filekind, copyhelp, copytick, benchcopy
    }

    static func runCopiesStep(_ command: CopiesStep, _ argument: String, _ model: AppModel) async {
        /// The nth row of duplicates in Copies.
        func duplicate(_ at: Int?) -> CopyGroup? {
            let dups = model.copyGroupsHere.filter { $0.kind == .duplicate }
            return at.flatMap { dups.indices.contains($0) ? dups[$0] : nil }
        }
        func toggleOpen(_ id: String) {
            if model.copiesOpen.contains(id) { model.copiesOpen.remove(id) } else { model.copiesOpen.insert(id) }
        }
        switch command {
        case .copyset:
            // copyset path: the set that holds this, pointed at in the inspector, as leaving one of its copies' lines does.
            guard let node = resolve(argument, model), let group = model.copyGroupsHere.first(where: { $0.nodes.contains(node) }) else {
                print("copyset \(argument): no set"); return
            }
            model.pointAtCopyGroup(group)
            print("copyset \(argument): \(group.title), \(group.nodes.count) places")
        case .copies:
            // Copies looks only when it's open, so this waits for it to finish, then says what it found and what it cost.
            let started = CFAbsoluteTimeGetCurrent()
            while model.copies == nil || model.copiesReading, CFAbsoluteTimeGetCurrent() - started < 40 {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let copies = model.copies, !model.copiesReading else {
                print(
                    "copies: not done after \(Int(CFAbsoluteTimeGetCurrent() - started)) s: map \(model.copies == nil ? "none" : "there"), reading \(model.copiesReading), \(model.copiesGroupsDone) of \(model.copiesGroupsTotal), partial \(model.tree?.isPartial == true)"
                )
                break
            }
            for kind in CopyGroup.Kind.allCases {
                let groups = copies.groups.filter { $0.kind == kind }
                let bytes = groups.reduce(UInt64(0)) { $0 &+ (kind == .duplicate ? $1.back : $1.size) }
                print("copies \(kind.title): \(groups.count), \(formatBytes(bytes))")
            }
            print(
                "copies back \(formatBytes(copies.back)), stored once \(formatBytes(copies.storedOnce)); read \(formatBytes(model.copiesBytesRead)) of \(model.copiesGroupsTotal) same-size sets in \(String(format: "%.2f", model.copiesSeconds ?? 0)) s, \(model.copiesRemembered) remembered"
            )
            for g in copies.groups.prefix(14) {
                print(
                    "  \(g.kind.title): \(g.title) · \(formatBytes(g.kind == .duplicate ? g.back : g.size)) · \(g.others.count + (g.home != 0 ? 1 : 0)) places"
                )
            }
        case .copyrow:
            // copyrow 2: point at the nth row in Copies, as the pointer would. Nothing after it: the pointer leaves.
            if let at = Int(argument), model.copyGroupsHere.indices.contains(at) {
                model.pointAtCopyGroup(model.copyGroupsHere[at])
            } else {
                model.pointAtCopyGroup(nil)
            }
        case .copyopen:
            // copyopen links: open one of Copies' folded lists, or close it if it's open.
            toggleOpen(argument)
        case .copyopenrow:
            // copyopenrow 0: open the nth row of duplicates in Copies, or close it.
            if let group = duplicate(Int(argument)) { toggleOpen(group.id) }
        case .copyline:
            // copyline 0 1: point at the second copy listed in the first row of duplicates, as the pointer would on its line.
            let parts = argument.split(separator: " ").compactMap { Int($0) }
            if parts.count == 2, let g = duplicate(parts[0]) {
                let lines = g.files > 1 ? [g.home] + g.others : g.keepers + g.extras
                if lines.indices.contains(parts[1]) { model.pointAtCopy(lines[parts[1]], of: g) } else { print("copyline \(argument): no such line") }
            }
        case .copykeep:
            // copykeep 0: keep the first extra copy of the nth row of duplicates instead of the one that stays now.
            if let group = duplicate(Int(argument)), let first = group.files > 1 ? group.others.first : group.extras.first {
                model.keepCopy(first, of: group)
            }
        case .copylink, .copyact:
            // copylink 0: hardlink the nth row of duplicates; copyact 0 symlink (or delete, hardlink): what its buttons do. Like
            // clean, only ever inside the throwaway test disk.
            let parts = argument.split(separator: " ")
            let action = command == .copyact ? parts.dropFirst().first.flatMap { AppModel.CopyAction(rawValue: String($0)) } : .hardlink
            if let group = duplicate(parts.first.flatMap { Int($0) }), let action { model.takeCopies(group, action) }
            while model.cleanProgress != nil { try? await Task.sleep(for: .milliseconds(100)) }
        case .filekind:
            // filekind /a/path: what's there now, a file, a symlink and where it points, or nothing, for checking an action.
            if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: argument) {
                print("filekind symlink -> \(target)")
            } else if FileManager.default.fileExists(atPath: argument) {
                print("filekind file")
            } else {
                print("filekind missing")
            }
        case .copyhelp:
            // copyhelp: open or close the ? at the top of Copies.
            model.copiesHelpShown.toggle()
        case .copytick:
            // copytick 2: tick the nth row of duplicates in Copies, so its extra copies go with the next clean.
            if let group = duplicate(Int(argument)) { model.toggleDuplicate(group) }
        case .benchcopy:
            // benchcopy /from -> /into: the real copy and check, timed. Only ever inside the throwaway test disk.
            let parts = argument.components(separatedBy: " -> ")
            guard parts.count == 2 else { return }
            let started = DispatchTime.now()
            do {
                try Cleaner.copyAndVerify(parts[0], into: parts[1], stop: LockedFlag()) { _ in }
                print(String(format: "benchcopy: %.0f ms", milliseconds(since: started)))
            } catch {
                print("benchcopy failed: \(error)")
            }
        }
    }

    /// Free Up: ticking, checking, cleaning and undoing.
    enum PlanStep: String, CaseIterable {
        case tick, plan, recommended, boxes, box, point, pointat, open, review, checked, clean, empty, undo, othercopies, refreshcheck, othercopy,
            moveplan, tryagain, uninstallplan, keep, after, expand, busy, cleananyway, button
    }

    static func runPlanStep(_ command: PlanStep, _ argument: String, _ model: AppModel) async {
        /// A suggestion in Free Up, by its title.
        func shownRow(_ title: String) -> WinRow? {
            let row = model.shownRows.first { $0.title == title }
            if row == nil { print("no such row: \(title)") }
            return row
        }
        /// Something planned, by its first path.
        func plannedItem(_ path: String) -> PlanItem? {
            let item = model.plan.items.first { $0.paths.first == path }
            if item == nil { print("no such planned thing: \(path)") }
            return item
        }
        switch command {
        case .tick:
            let rows = model.shownRows.filter(\.isPlannable)
            if let i = Int(argument) {
                if rows.indices.contains(i) { model.toggle(rows[i]) } else { print("no row \(i): \(rows.count) can be ticked") }
            } else if let row = rows.first(where: { $0.title == argument }) {
                model.toggle(row)
            } else {
                print("no such row: \(argument)")
            }
        case .plan:
            if let node = resolve(argument, model) { model.togglePiece(node) } else { print("no such path: \(argument)") }
        case .recommended:
            // recommended: presses Select recommended. recommended point / recommended leave: the pointer on it, and off it.
            if argument == "point" {
                model.pointAtRecommended(true)
            } else if argument == "leave" {
                model.pointAtRecommended(false)
            } else {
                model.selectRecommended()
            }
        case .boxes:
            // boxes: every box in Free Up as it's listed, with what's in it.
            for box in model.boxes {
                print(
                    "box \(box.title) · \(box.isShortlist ? "shortlist" : formatBytes(box.bytes)) · \(box.detail) · \(box.rows.count) rows, \(box.recommended.count) recommended"
                )
            }
        case .box:
            // box quick, box models: ticks a box in the inspector, by its id or its title.
            if let box = model.boxes.first(where: { $0.id == argument || $0.title == argument }) {
                model.toggle(box)
            } else {
                print("no such box: \(argument)")
            }
        case .point:
            // point models: as if the pointer were on that box in the inspector. With nothing after it, the pointer leaves.
            if argument.isEmpty {
                model.point(at: nil)
            } else if let box = model.boxes.first(where: { $0.id == argument || $0.title == argument }) {
                model.point(at: box)
            } else {
                print("no such box: \(argument)")
            }
        case .pointat:
            // pointat Title: as if the pointer were on one thing in the inspector.
            if let box = model.boxes.first(where: { $0.rows.contains { $0.title == argument } }),
                let row = box.rows.first(where: { $0.title == argument })
            {
                model.point(at: box, row: row)
            } else {
                print("no such thing: \(argument)")
            }
        case .open:
            // open quick, open Caches: opens a box in the inspector, by its id or its title.
            model.openBoxes.insert(model.boxes.first { $0.title == argument }?.id ?? argument)
        case .review:
            // Looks at what's selected now.
            model.runChecks()
        case .checked:
            // Waits for the checks to finish, and says how long they took.
            let start = DispatchTime.now()
            while model.isChecking { try? await Task.sleep(for: .milliseconds(50)) }
            print(String(format: "checks took %.2f s", seconds(since: start)))
        case .clean:
            // Only ever acts inside the throwaway test disk: see Cleaner.onlyInside.
            model.cleanNow()
            if argument != "nowait" { while model.cleanProgress != nil { try? await Task.sleep(for: .milliseconds(50)) } }
        case .empty:
            model.emptyNow()
            if argument != "nowait" { while model.afterClean?.isEmptying == true { try? await Task.sleep(for: .milliseconds(50)) } }
        case .undo:
            model.undoClean()
            if argument != "nowait" { while model.isPuttingBack { try? await Task.sleep(for: .milliseconds(50)) } }
        case .othercopies:
            // othercopies Title: what's known about the other copies of a suggestion in Free Up.
            guard let tree = model.tree, let row = model.shownRows.first(where: { $0.title == argument }) else {
                print("no such row: \(argument)"); return
            }
            let video = tree.links.filter { $0.kind == Kind.video.rawValue }
            let found = Accounting.otherCopies(of: row.nodes, in: tree)
            let viaVideo = Accounting.otherCopies(of: row.nodes, in: tree, links: video)
            print(
                "row bytes \(formatBytes(row.bytes)) paper \(formatBytes(row.paperBytes)) copies \(row.otherCopies.count); via video \(viaVideo.folders.count) \(formatBytes(viaVideo.bytes)); nodes \(row.nodes.map { tree.friendlyPath($0) })"
            )
            print(
                "links \(tree.links.count), video links \(video.count), found \(found.folders.count) folders, \(formatBytes(found.bytes)): \(found.folders.prefix(3).map { tree.friendlyPath($0) })"
            )
        case .refreshcheck:
            // A refresh of the map on screen, then a full read straight after, and what differs between them. Reads only.
            guard let tree = model.tree, let volume = model.volume, let journal = model.journal, journal.base == tree.journal else {
                print("refreshcheck: nothing to refresh (whole \(model.tree?.isWhole ?? false), journal \(model.journal != nil))")
                return
            }
            let rules = model.rules
            let access = model.hasFullAccess
            let result = await Task.detached(priority: .userInitiated) { () -> String in
                Self.compareRefresh(of: tree, volume: volume, journal: journal, rules: rules, fullAccess: access)
            }.value
            print(result)
        case .othercopy:
            if let row = shownRow(argument) { model.toggleOtherCopies(of: row) }
        case .moveplan:
            // moveplan /path/to/thing -> /folder/it/goes/into
            let parts = argument.components(separatedBy: " -> ")
            if parts.count == 2, let item = model.plan.items.first(where: { $0.paths.first == parts[0] }) {
                model.setStep(.move(folder: parts[1]), for: item.id)
            } else {
                print("no such planned thing: \(argument)")
            }
        case .tryagain:
            if let item = plannedItem(argument) { model.tryAgain(item) }
        case .uninstallplan:
            // uninstallplan /path/to/Some.app: the planned thing becomes an uninstall, as an unused app's suggestion is.
            if let item = plannedItem(argument) { model.setStep(.uninstall, for: item.id) }
        case .keep:
            if let row = shownRow(argument) { model.keep(row) }
        case .after:
            model.setPreviewAfter(argument != "off")
        case .expand:
            if let row = shownRow(argument) { model.toggleExpanded(row) }
        case .busy:
            // busy anyway|cancel: what Send to Trash is asking, because something is using the folder, and the answer.
            print("busy: \(model.busyToSend.map { "\($0.title) is in use. \($0.why)" } ?? "nothing asked")")
            guard let busy = model.busyToSend else { return }
            if argument.hasPrefix("/") {
                // A picture of the question, which stays open.
                try? await Task.sleep(for: .milliseconds(500))
                if let sheet = NSApp.windows.first(where: { $0.isVisible && $0.sheetParent != nil }) {
                    await picture(of: sheet, to: argument)
                } else {
                    print("no sheet to picture: \(NSApp.windows.map(\.title))")
                }
                return
            }
            model.busyToSend = nil
            if argument == "anyway" {
                model.sendAnyway(busy)
                while model.cleanProgress != nil { try? await Task.sleep(for: .milliseconds(50)) }
            }
        case .cleananyway:
            if let item = plannedItem(argument) { model.acceptInUse(for: item.id) }
        case .button:
            // What the button under the Free Up list says, what's held back, and why.
            print(
                "ready \(model.readyItems.count) of \(model.plan.count); held: \(model.heldBackItems.map { "\($0.title): \(model.checks[$0.id]?.problems.map(\.text) ?? [])" })"
            )
        }
    }
}
