import AppKit
import SwiftUI

/// Backup: big files to move to another drive, what's selected to go, and what has gone, each with what can be done with it.
struct BackupPanel: View {
    let model: AppModel
    /// What a delete asks about. What it asks stays as it was after a click, while the question goes away: only whether
    /// it's asked changes.
    @State private var lastCopies: [MovedNote] = []
    @State private var asksLastCopies = false
    @State private var driveFiles: [DriveFile] = []
    @State private var asksDriveFiles = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Kit.Space.section) {
                if model.view == .changes { ChangesList(model: model) }
                header
                // What's selected turns into the run's card while it's moved, in the same place. Once the run is over, what's
                // still selected (a file that failed, or something picked since) is back under it.
                if let job = model.driveJob { DriveJobCard(model: model, job: job) }
                if model.driveJob?.isRunning != true {
                    selected
                    driveSelected
                }
                candidates
                moved
                kept
            }
            .padding(Kit.panelInset)
        }
        .scrollEdgeEffectStyle(.soft, for: .all)
        .scrollIndicators(.never)
        .keepsItsPlace("backup", in: model)
        .alert(
            Self.deleteTitle(lastCopies.count, name: lastCopies.first?.name, drive: lastCopies.first?.driveName),
            isPresented: $asksLastCopies, presenting: lastCopies
        ) { notes in
            Button(UIText.Inspector.Backup.delete, role: .destructive) { model.deleteLastCopy(notes) }
            Button(UIText.Inspector.Backup.cancel, role: .cancel) {}
        } message: { notes in
            let bytes = notes.reduce(UInt64(0)) { $0 &+ $1.size }
            Text(UIText.Inspector.Backup.onlyCopy(formatBytes(bytes)))
        }
        .alert(
            Self.deleteTitle(driveFiles.count, name: driveFiles.first?.title, drive: driveFiles.first?.driveName),
            isPresented: $asksDriveFiles, presenting: driveFiles
        ) { files in
            Button(UIText.Inspector.Backup.delete, role: .destructive) { model.deleteFromDrive(files) }
            Button(UIText.Inspector.Backup.cancel, role: .cancel) {}
        } message: { files in
            let last = files.filter { $0.place != .both }.count
            let drive = files.first?.driveName
            Text(
                last == files.count
                    ? UIText.Inspector.Backup.notOnThisMac(trashOf: drive) : UIText.Inspector.Backup.someNotOnThisMac(last, trashOf: drive))
        }
    }

    /// What a delete from a drive asks: the file by name, or how many.
    private static func deleteTitle(_ count: Int, name: String?, drive: String?) -> String {
        count == 1 ? UIText.Inspector.Backup.deleteOne(name ?? "", from: drive) : UIText.Inspector.Backup.deleteMany(count, from: drive)
    }

    // MARK: Where things go

    /// The drive itself is shown and chosen at the bottom right, and the cards say where files go. Up here: that there's none
    /// yet, what its file system can't take, and what the colours of both halves mean.
    @ViewBuilder
    private var header: some View {
        let destination = model.backup.destination
        let tooBig = destination?.drive.largestFile != nil
        if destination == nil || tooBig || model.pair != nil {
            VStack(alignment: .leading, spacing: Kit.Space.medium) {
                if destination == nil {
                    Text(UIText.Inspector.Backup.noDriveChosen)
                        .font(Kit.Font.note)
                        .foregroundStyle(Kit.Text.secondary)
                        .padding(.horizontal, Kit.rowInset)
                }
                if let destination, tooBig {
                    CardNote(
                        text: UIText.Inspector.Backup.noFilesOver4GB(destination.drive.name), colour: Kit.amber,
                        symbol: "exclamationmark.triangle.fill"
                    ) {}
                    .padding(.horizontal, Kit.rowInset)
                }
                if let pair = model.pair { PairLegend(model: model, pair: pair) }
            }
        }
    }

    // MARK: Selected

    @ViewBuilder
    private var selected: some View {
        let items = model.backup.items
        if !items.isEmpty {
            let summary = model.backupSummary()
            let move = model.backupActions.first { $0.kind == .move }
            BackupSelectionCard(
                model: model, summary: summary, agents: items.compactMap(\.agent),
                warning: move.flatMap { move -> String? in
                    if let blocked = move.blocked { return model.destinationDrive == nil ? nil : blocked }
                    let stay = items.count - move.files
                    return stay > 0 ? UIText.Inspector.Backup.cantMove(stay, to: model.backup.destination?.drive.name) : nil
                }
            ) {
                actions(onDrive: false)
            } content: {
                BackupPickList(
                    picks: items.map { item in
                        let nothing = summary.freesNothing.contains(item.path)
                        let tooBig = model.backup.destination?.drive.largestFile.map { item.bytes > $0 } == true
                        return BackupPick(
                            path: item.path, title: item.title, bytes: item.bytes,
                            warning: tooBig ? model.backupWarning(item) : (nothing ? UIText.Shared.freesNothing : nil),
                            help: [item.reason, nothing ? model.backupWarning(item) : nil].compactMap { $0 }.joined(separator: "\n"),
                            deselect: { model.deselectForBackup([item.path]) }, keep: { model.keepOnMac(item.path, true) })
                    }, enabled: !model.isCleaning, openAtFirst: model.macPicksOpen,
                    deselect: { picks in _ = model.deselectForBackup(picks.map(\.path)) })
            }
        }
    }

    // MARK: Picked on the drive's half

    @ViewBuilder
    private var driveSelected: some View {
        let files = model.driveSelection
        if let first = files.first {
            DriveSelectionCard(model: model, files: files, driveName: first.driveName) {
                actions(onDrive: true)
            } content: {
                BackupPickList(
                    picks: files.map { file in
                        BackupPick(
                            path: file.path, title: file.title, bytes: file.bytes, warning: nil,
                            help: file.place.title(drive: file.driveName, source: model.sourceName),
                            deselect: { model.deselectDriveFile(file) }, keep: nil)
                    }, enabled: !model.isCleaning, openAtFirst: model.drivePicksOpen,
                    deselect: { picks in
                        let gone = Set(picks.map(\.path))
                        Motion.animate(.snappy(duration: 0.2)) { model.driveSelection.removeAll { gone.contains($0.path) } }
                        model.refreshRing(.live)
                    }, folderName: { model.shownFolder($0) })
            }
        }
    }

    // MARK: What can be done

    /// Everything that fits what's selected on one side, but the one the big button below does: that one is pressed there, and
    /// why it can't run now is said there too.
    private func actions(onDrive: Bool) -> some View {
        let all = model.backupActions
        let main = BackupBar.main(of: all)
        return BackupActionButtons(
            actions: all.filter { $0.id != main?.id && $0.kind.isForDrive == onDrive }, enabled: !model.isCleaning, said: main?.blocked
        ) { action in
            // Deleting what this Mac doesn't also have is asked about first.
            if action.kind == .delete, model.deleteNeedsAsking {
                driveFiles = model.driveSelection
                asksDriveFiles = true
            } else {
                model.perform(action)
            }
        }
    }

    // MARK: Big files here

    @ViewBuilder
    private var candidates: some View {
        let rows = model.backupCandidatesWaiting()
        PanelSection(title: UIText.Inspector.Backup.largeFiles) {
            // In Changes, the Untouched window over the panel says how old, so there's one picker, not two.
            if model.view != .changes {
                HStack(spacing: Kit.Space.regular) {
                    PickerLabel(text: UIText.Inspector.untouched)
                    Segmented(
                        name: UIText.Inspector.untouchedFor, options: [0, 30, 182, 365], selection: model.backupAge, title: Self.ageTitle,
                        help: { $0 == 0 ? UIText.Inspector.Backup.showEveryLargeFile : UIText.Inspector.Backup.showUnchangedFor(Self.ageTitle($0)) },
                        fills: true
                    ) { age in
                        model.backupAge = age
                    }
                }
                .padding(.horizontal, Kit.rowInset)
                .padding(.bottom, Kit.Space.small)
            }
            if !model.hasFullAccess {
                AccessNote(model: model)
            } else if rows.isEmpty {
                // Big files that are all selected, or on the drive already, leave nothing else to list.
                EmptyNote(
                    title: model.workTree?.isPartial == true
                        ? UIText.Shared.waitingForScan
                        : model.backupCandidates().isEmpty
                            ? UIText.Inspector.Backup.noFilesOverHere(formatBytes(BackupState.smallest)) : UIText.Inspector.Backup.nothingElseHere)
            }
            let shown = Array(rows.prefix(BackupState.mostListed))
            let names = model.workTree.map { tree in shown.map { tree.name($0) } } ?? []
            let forms = Dictionary(zip(shown, ListNames.forms(names)), uniquingKeysWith: { a, _ in a })
            if !shown.isEmpty {
                LongRows(shown, id: \.self, name: "backup.largeFiles", in: model) { node in
                    candidate(node, titles: forms[node] ?? [])
                }
            }
            if rows.count > shown.count {
                MoreLine(text: UIText.Inspector.moreSmaller(rows.count - shown.count))
                    .padding(.horizontal, Kit.rowInset)
            }
        }
    }

    @ViewBuilder
    private func candidate(_ node: UInt32, titles: [String]) -> some View {
        let tree = model.workTree
        let visible = PathMath.visible(tree?.path(node) ?? "")
        let when = tree?.newest[Int(node)] ?? 0
        let age = when > 0 ? LastUse.ago(Date(timeIntervalSince1970: TimeInterval(when)), now: Date()) : nil
        let line = { (folder: String) in age.map { UIText.Inspector.Backup.folderAndAge(folder, $0) } ?? folder }
        let folders = ListNames.folderForms(ofFile: visible)
        ListRow(
            title: tree?.name(node) ?? "", titles: titles,
            detail: line(folders[0]), details: folders.map(line),
            trailing: formatBytes(tree?.totals[Int(node)] ?? 0),
            isLit: model.listCursor.isLit(ListStop.id(ofFile: node)),
            onTap: model.isCleaning
                ? nil
                : {
                    model.dropCursor()
                    model.selectForBackup([visible])
                }
        ) {
            TickMark(false, color: Kit.blue)
                .help(UIText.Inspector.Backup.select)
        }
        .id(ListStop.id(ofFile: node))
        .contextMenu {
            Button(UIText.Shared.showInFinder) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: visible)]) }
            Button(UIText.Inspector.Backup.keepOn(model.sourceName.inAction)) { model.keepOnMac(visible, true) }
        }
    }

    private static func ageTitle(_ days: Int) -> String {
        switch days {
        case 0: UIText.Inspector.Backup.anyTime
        case 30: UIText.Inspector.Backup.oneMonth
        case 182: UIText.Inspector.Backup.sixMonths
        case 365: UIText.Inspector.Backup.oneYear
        default: UIText.Inspector.Backup.days(days)
        }
    }

    // MARK: Moved

    @ViewBuilder
    private var moved: some View {
        if !model.movedNotes.isEmpty {
            let total = model.movedNotes.reduce(UInt64(0)) { $0 &+ $1.size }
            PanelSection(
                title: UIText.Inspector.Backup.movedList, trailing: UIText.Inspector.Backup.filesAndSize(model.movedNotes.count, formatBytes(total))
            ) {
                Button(UIText.Inspector.Backup.verifyAll) { model.verifyMoved(model.movedNotes.filter { model.drive(of: $0) != nil }) }
                    .buttonStyle(.pill(Kit.blue))
                    .disabled(model.isCleaning || !model.movedNotes.contains { model.drive(of: $0) != nil })
                    .help(UIText.Inspector.Backup.verifyAllHelp)
                    .padding(.leading, Kit.rowInset)
                    .padding(.bottom, Kit.Space.tight)
                let shown = Array(model.movedNotes.prefix(BackupState.mostListed))
                let forms = Dictionary(zip(shown.map(\.notePath), ListNames.forms(shown.map(\.name))), uniquingKeysWith: { a, _ in a })
                LongRows(shown, id: \.notePath, name: "backup.moved", in: model) { note in
                    movedRow(note, titles: forms[note.notePath] ?? [])
                }
                if model.movedNotes.count > shown.count {
                    let rest = model.movedNotes.dropFirst(shown.count)
                    MoreLine(text: UIText.Inspector.moreWithSize(rest.count, formatBytes(rest.reduce(UInt64(0)) { $0 &+ $1.size })))
                        .padding(.horizontal, Kit.rowInset)
                }
            }
        }
    }

    @ViewBuilder
    private func movedRow(_ note: MovedNote, titles: [String]) -> some View {
        let connected = model.drive(of: note) != nil
        let line = { (folder: String) in UIText.Inspector.Backup.movedDetail(note.driveName, connected: connected, folder) }
        let folders = ListNames.folderForms(ofFile: note.originalPath)
        ListRow(
            title: note.name, titles: titles,
            detail: line(folders[0]), details: folders.map(line),
            trailing: formatBytes(note.size)
        ) {
            Image(systemName: "externaldrive")
                .font(Kit.Font.name)
                .foregroundStyle(Kit.Text.tertiary)
        }
        .contextMenu {
            Button(UIText.Inspector.Backup.moveBack) { model.bringBack([note]) }.disabled(!connected || model.isCleaning)
            Button(UIText.Inspector.Backup.verify) { model.verifyMoved([note]) }.disabled(!connected || model.isCleaning)
            if model.noteFiles.contains(note.notePath) {
                Button(UIText.Inspector.Backup.showNoteInFinder) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: note.notePath)])
                }
            }
            if let drive = model.drive(of: note) {
                Button(UIText.Inspector.Backup.showOn(drive.name)) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: note.pathOnDrive(mountedAt: drive.mountPath))])
                }
            }
            Divider()
            Button(UIText.Inspector.Backup.removeFromList) { model.removeFromMoved(note) }.disabled(model.isCleaning)
            Button(UIText.Inspector.Backup.deleteFrom(note.driveName), role: .destructive) {
                lastCopies = [note]
                asksLastCopies = true
            }
            .disabled(!connected || model.isCleaning)
        }
    }

    @ViewBuilder
    private var kept: some View {
        let keep = model.backup.keep
        if !keep.isEmpty {
            Fold(title: UIText.Inspector.Backup.keptOn(model.sourceName.inAction), count: "\(keep.count)", isOpen: model.fold("keptOnMac")) {
                ForEach(keep.prefix(KeptLine.most), id: \.self) { path in
                    KeptLine(title: DiskTree.friendly(path)) { model.keepOnMac(path, false) }
                }
                if keep.count > KeptLine.most { KeptLine.more(keep.count - KeptLine.most) }
            }
        }
    }
}

/// What the colours of both sides mean, with how many files and how much each has, counted once. What's only on this Mac
/// can be selected from here. While the drive is unplugged, when its half was read.
private struct PairLegend: View {
    let model: AppModel
    let pair: PairPicture

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if !pair.online {
                Text(
                    pair.readAt.map { UIText.Inspector.Backup.lastRead(pair.driveName, LastUse.ago($0, now: Date())) }
                        ?? UIText.Inspector.Backup.notReadYet(pair.driveName)
                )
                .font(Kit.Font.detail)
                .foregroundStyle(Kit.amber)
            }
            ForEach(PairPlace.allCases, id: \.self) { place in
                if let count = pair.counts[place], count.files > 0 {
                    HStack(spacing: 7) {
                        // The colours are the ring's in Backed Up; in Map the ring has the map's own.
                        if model.view == .copies {
                            Circle()
                                .fill(Color(linearP3: place.colour))
                                .frame(width: 8, height: 8)
                        }
                        Text(place.title(drive: pair.driveName, source: pair.source))
                            .font(Kit.Font.detail)
                            .foregroundStyle(Kit.Text.secondary)
                        if place == .onlyMac {
                            Button(UIText.Inspector.Backup.select) { model.selectOnlyOnMac() }
                                .buttonStyle(.textLink(Kit.blue))
                                .disabled(model.isCleaning)
                                .help(UIText.Inspector.Backup.selectOnlyOnHelp(pair.source.inText))
                        }
                        Spacer(minLength: Kit.Space.medium)
                        Text(UIText.Inspector.Backup.filesAndSize(count.files, formatBytes(count.bytes)))
                            .font(Kit.Font.detail.monospacedDigit())
                            .foregroundStyle(Kit.Text.tertiary)
                    }
                }
            }
        }
        .padding(.horizontal, Kit.rowInset)
    }
}
