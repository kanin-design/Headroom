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

    /// The most files a list here shows before saying how many more.
    private static let most = 80

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Kit.Space.section) {
                header
                // What's selected turns into the run's card while it's moved, in the same place. Once the run is over, what's
                // still selected (a file that failed, or something picked since) is back under it, with what can be done.
                if let job = model.driveJob { DriveJobCard(model: model, job: job) }
                if model.driveJob?.isRunning != true {
                    selected
                    driveSelected
                    actions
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
            SelectionCard(model: model, summary: summary, agents: items.compactMap(\.agent)) {
                PickList(
                    picks: items.map { item in
                        let nothing = summary.freesNothing.contains(item.path)
                        let tooBig = model.backup.destination?.drive.largestFile.map { item.bytes > $0 } == true
                        return Pick(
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
                PickList(
                    picks: files.map { file in
                        Pick(
                            path: file.path, title: file.title, bytes: file.bytes, warning: nil, help: file.place.title(drive: file.driveName),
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

    /// Everything that fits what's selected, but the one the big button below does: that one is pressed there, and why it
    /// can't run now is said there too.
    @ViewBuilder
    private var actions: some View {
        let all = model.backupActions
        let main = BackupBar.main(of: all)
        let list = all.filter { $0.id != main?.id }
        if !list.isEmpty {
            PanelSection(title: UIText.Inspector.Backup.actions) {
                VStack(spacing: Kit.Space.medium) {
                    ForEach(list) { action in
                        ActionCard(action: action, enabled: !model.isCleaning, saidBelow: main?.blocked) {
                            // Deleting what this Mac doesn't also have is asked about first.
                            if action.kind == .delete, model.deleteNeedsAsking {
                                driveFiles = model.driveSelection
                                asksDriveFiles = true
                            } else {
                                model.perform(action)
                            }
                        }
                    }
                }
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
                        help: { $0 == 0 ? UIText.Inspector.Backup.showEveryLargeFile : UIText.Inspector.Backup.showUnchangedFor(Self.ageTitle($0)) }
                    ) { age in
                        model.backupAge = age
                    }
                }
                .padding(.leading, Kit.rowInset)
                .padding(.bottom, Kit.Space.small)
            }
            if rows.isEmpty {
                // Big files that are all selected, or on the drive already, leave nothing else to list.
                EmptyNote(
                    title: model.workTree?.isPartial == true
                        ? UIText.Shared.waitingForScan
                        : model.backupCandidates().isEmpty
                            ? UIText.Inspector.Backup.noFilesOverHere(formatBytes(BackupState.smallest)) : UIText.Inspector.Backup.nothingElseHere)
            }
            let shown = Array(rows.prefix(Self.most))
            let names = model.workTree.map { tree in shown.map { tree.name($0) } } ?? []
            let forms = Dictionary(zip(shown, ListNames.forms(names)), uniquingKeysWith: { a, _ in a })
            ForEach(shown, id: \.self) { node in
                if let tree = model.workTree, let path = tree.path(node) {
                    let visible = PathMath.visible(path)
                    let when = tree.newest[Int(node)]
                    let age = when > 0 ? LastUse.ago(Date(timeIntervalSince1970: TimeInterval(when)), now: Date()) : nil
                    let line = { (folder: String) in age.map { UIText.Inspector.Backup.folderAndAge(folder, $0) } ?? folder }
                    let folders = ListNames.folderForms(ofFile: visible)
                    ListRow(
                        title: tree.name(node), titles: forms[node] ?? [],
                        detail: line(folders[0]), details: folders.map(line),
                        trailing: formatBytes(tree.totals[Int(node)]),
                        onTap: model.isCleaning ? nil : { model.selectForBackup([visible]) }
                    ) {
                        TickMark(false, color: Kit.blue)
                            .help(UIText.Inspector.Backup.select)
                    }
                    .contextMenu {
                        Button(UIText.Shared.showInFinder) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: visible)]) }
                        Button(UIText.Inspector.Backup.keepOnMac) { model.keepOnMac(visible, true) }
                    }
                }
            }
            if rows.count > shown.count {
                MoreLine(text: UIText.Inspector.moreSmaller(rows.count - shown.count))
                    .padding(.horizontal, Kit.rowInset)
            }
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
                let shown = Array(model.movedNotes.prefix(Self.most))
                let forms = Dictionary(zip(shown.map(\.notePath), ListNames.forms(shown.map(\.name))), uniquingKeysWith: { a, _ in a })
                ForEach(shown, id: \.notePath) { note in
                    let connected = model.drive(of: note) != nil
                    let line = { (folder: String) in UIText.Inspector.Backup.movedDetail(note.driveName, connected: connected, folder) }
                    let folders = ListNames.folderForms(ofFile: note.originalPath)
                    ListRow(
                        title: note.name, titles: forms[note.notePath] ?? [],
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
                if model.movedNotes.count > shown.count {
                    let rest = model.movedNotes.dropFirst(shown.count)
                    MoreLine(text: UIText.Inspector.moreWithSize(rest.count, formatBytes(rest.reduce(UInt64(0)) { $0 &+ $1.size })))
                        .padding(.horizontal, Kit.rowInset)
                }
            }
        }
    }

    @ViewBuilder
    private var kept: some View {
        let keep = model.backup.keep
        if !keep.isEmpty {
            Fold(title: UIText.Inspector.Backup.keptOnMac, count: "\(keep.count)", isOpen: model.fold("keptOnMac")) {
                ForEach(keep.prefix(KeptLine.most), id: \.self) { path in
                    KeptLine(title: DiskTree.friendly(path)) { model.keepOnMac(path, false) }
                }
                if keep.count > KeptLine.most { KeptLine.more(keep.count - KeptLine.most) }
            }
        }
    }
}

/// What's selected for Backup: a ring of how much of it frees space on the Mac, what it comes to, who picked it, where it
/// goes and the room left there, then the files by folder. Moving it turns this card into the run's, in the same place.
private struct SelectionCard<Content: View>: View {
    let model: AppModel
    let summary: BackupSummary
    /// Each selected file's agent, for those an agent picked.
    let agents: [String]
    @ViewBuilder let content: () -> Content

    var body: some View {
        let share = summary.bytes == 0 ? 1 : min(Double(summary.frees) / Double(summary.bytes), 1)
        RingCard(title: UIText.Inspector.selectedTitle(formatBytes(summary.bytes))) {
            CardRing(fraction: share, upTo: 1, accent: Kit.blue, text: "\(summary.files)")
                .help(UIText.Inspector.Backup.selectedCount(summary.files))
        } lines: {
            CardLine(text: freesText(summary.frees, on: UIText.Shared.thisMacInText))
            if let chip = AgentChip(agents: agents, of: summary.files) { chip }
        } content: {
            if let destination = model.backup.destination {
                let drive = model.connected(destination.drive)
                RoomBar(
                    place: UIText.Inspector.Backup.place(destination.title, BackupPaths.macFolder), capacity: drive?.capacity ?? 0,
                    free: drive?.free ?? 0,
                    adds: summary.bytes,
                    trailing: drive.map { UIText.Inspector.freeAfter(formatBytes($0.free &- min($0.free, summary.bytes))) }
                        ?? UIText.Shared.notConnected,
                    trailingColour: drive == nil ? Kit.amber : Kit.Text.tertiary)
            }
            if !summary.freesNothing.isEmpty {
                CardNote(
                    text: UIText.Inspector.Backup.filesFreeNothing(summary.freesNothing.count),
                    colour: Kit.amber, symbol: "exclamationmark.triangle.fill"
                ) {
                    Button(UIText.Inspector.Backup.deselect) {
                        Motion.animate(.snappy(duration: 0.2)) { _ = model.deselectForBackup(Array(summary.freesNothing)) }
                    }
                    .buttonStyle(.textLink(Kit.blue))
                    .disabled(model.isCleaning)
                }
            }
            Divider().overlay(Kit.Fill.hairline)
            content()
                .padding(.horizontal, -Kit.rowInset)
        }
    }
}

/// What's picked on the drive's half, as the Mac's selection is shown: a ring of how much of it isn't on this Mac, what it
/// comes to, and this Mac's room for what copying it back would add, then the files by folder.
private struct DriveSelectionCard<Content: View>: View {
    let model: AppModel
    let files: [DriveFile]
    let driveName: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        let bytes = files.reduce(UInt64(0)) { $0 &+ $1.bytes }
        let away = files.filter { $0.place == .onlyDrive || $0.place == .moved }
        let awayBytes = away.reduce(UInt64(0)) { $0 &+ $1.bytes }
        let share = away.isEmpty || bytes == 0 ? 1 : min(Double(awayBytes) / Double(bytes), 1)
        RingCard(title: UIText.Inspector.Backup.selectedOn(formatBytes(bytes), driveName)) {
            CardRing(fraction: share, accent: Kit.blue, text: "\(files.count)")
                .help(UIText.Inspector.Backup.selectedCount(files.count))
        } lines: {
            CardLine(
                text: away.isEmpty
                    ? UIText.Inspector.Backup.allOnThisMacToo
                    : (away.count == files.count && away.count > 1
                        ? UIText.Inspector.Backup.noneOnThisMac : UIText.Inspector.Backup.notOnThisMac(away.count)))
        } content: {
            let free = model.shownFree ?? 0
            RoomBar(
                icon: "internaldrive.fill", place: UIText.Shared.thisMac, capacity: model.shownCapacity, free: free, adds: awayBytes,
                trailing: UIText.Inspector.freeAfter(formatBytes(free &- min(free, awayBytes))))
            Divider().overlay(Kit.Fill.hairline)
            content()
                .padding(.horizontal, -Kit.rowInset)
        }
    }
}

/// A file picked for Backup, on either half, as the list shows it.
private struct Pick: Identifiable {
    let path: String
    let title: String
    let bytes: UInt64
    let warning: String?
    let help: String
    let deselect: () -> Void
    let keep: (() -> Void)?
    var id: String { path }
    var folder: String { (path as NSString).deletingLastPathComponent }
}

/// What's picked, a group for each folder, biggest first, each file with its tick. Closed when there's much in it, open when
/// there's little.
private struct PickList: View {
    let picks: [Pick]
    let enabled: Bool
    /// Whether a folder starts open: decided as the list starts, not as it grows.
    let openAtFirst: Bool
    let deselect: ([Pick]) -> Void
    /// How a folder is named: as a path you'd say, unless something better is given.
    var folderName: (String) -> String = { DiskTree.friendly($0) }

    /// A group for each folder, biggest first, and in each the biggest file first.
    private static func groups(_ picks: [Pick]) -> [FolderGroup<Pick>] {
        Dictionary(grouping: picks, by: \.folder)
            .map { (folder: $0.key, picks: $0.value.sorted { $0.bytes > $1.bytes }, bytes: $0.value.reduce(UInt64(0)) { $0 &+ $1.bytes }) }
            .sorted { $0.bytes > $1.bytes }
            .map {
                FolderGroup(folder: $0.folder, items: $0.picks, trailing: UIText.Inspector.Backup.filesAndSize($0.picks.count, formatBytes($0.bytes)))
            }
    }

    var body: some View {
        let groups = Self.groups(picks)
        let forms = ListNames.forms(in: groups, name: \.title)
        FolderGroups(
            groups: groups, openAtFirst: openAtFirst, folderName: folderName,
            menu: { group in
                AnyView(
                    Group {
                        Button(UIText.Shared.showInFinder) { NSWorkspace.shared.open(URL(fileURLWithPath: group.folder)) }
                        Button(UIText.Inspector.Backup.deselect) { deselect(group.items) }.disabled(!enabled)
                    })
            },
            row: { pick in
                ListRow(
                    title: pick.title, titles: forms[pick.path] ?? [], warning: pick.warning, trailing: formatBytes(pick.bytes),
                    onTap: enabled ? { pick.deselect() } : nil
                ) {
                    TickMark(true, color: Kit.blue)
                        .help(UIText.Inspector.Backup.deselect)
                }
                .help(pick.help)
                .contextMenu {
                    Button(UIText.Shared.showInFinder) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: pick.path)]) }
                    if let keep = pick.keep { Button(UIText.Inspector.Backup.keepOnMac, action: keep) }
                }
            })
    }
}

/// A run as it goes, on the same card as what was selected: the whole of it as a ring that fills, how far and how fast, what's
/// been freed, the drive filling as files land, the file it's on with its copy and its check as one bar of two halves, and
/// every file by folder with what became of it. Afterwards, how it ended and what needs a look.
private struct DriveJobCard: View {
    let model: AppModel
    let job: DriveJob

    private var accent: Color {
        if job.isRunning { return Kit.blue }
        return job.failedCount > 0 ? Kit.amber : Kit.green
    }

    private var total: UInt64 { job.entries.reduce(0) { $0 &+ $1.bytes } }

    var body: some View {
        RingCard(title: job.isRunning ? job.title : job.summary) {
            if job.isRunning {
                CardRing(fraction: job.fraction, accent: accent) {
                    CardRingText(text: UIText.Inspector.progressPercent(Int(job.fraction * 100)))
                        .contentTransition(.numericText(value: job.fraction))
                }
            } else {
                CardRing(ended: accent, symbol: job.failedCount > 0 ? "exclamationmark" : "checkmark")
            }
        } lines: {
            CardLine(text: job.status)
            if job.kind == .move, job.freed > 0 {
                CardLine(text: UIText.Inspector.Backup.freedOnThisMac(formatBytes(job.freed), running: job.isRunning))
            }
            if let agent = job.agent { AgentChip(name: agent) }
        } content: {
            if let room = job.room {
                // Afterwards, the drive's own count of what's free, which knows what its blocks took.
                let after = job.isRunning ? nil : model.backup.destination.flatMap { model.connected($0.drive) }.map(\.free)
                RoomBar(
                    place: room.place, capacity: room.capacity, free: room.free, adds: total, landed: job.landed,
                    trailing: UIText.Inspector.Backup.free(formatBytes(after ?? room.free &- min(room.free, job.landed))))
            }
            if job.isRunning, let index = job.current, index < job.entries.count {
                let entry = job.entries[index]
                VStack(alignment: .leading, spacing: Kit.Space.small) {
                    HStack {
                        Text(entry.title)
                            .font(Kit.Font.detail.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text(entry.step == .checking || job.kind == .verify ? UIText.Inspector.Backup.verifying : UIText.Inspector.Backup.copying)
                            .font(Kit.Font.detail)
                            .foregroundStyle(Kit.Text.tertiary)
                    }
                    FileBar(job: job, index: index, accent: accent)
                }
            }
            Divider().overlay(Kit.Fill.hairline)
            JobList(job: job, folderName: { folder in model.shownFolder(folder) })
                .padding(.horizontal, -Kit.rowInset)
            // Stop is the button under the inspector while it runs.
            if !job.isRunning {
                Button(UIText.Inspector.Backup.done) { model.dismissDriveJob() }
                    .buttonStyle(.pill)
            }
        }
    }
}

/// A run's files, a group for each folder, said once with how far it's got: the selected list's rows, with each file's step
/// where its tick was and what became of it where its size was. Open when there's little in the run, and where something
/// failed, with why right under it.
private struct JobList: View {
    let job: DriveJob
    let folderName: (String) -> String

    private struct Line: Identifiable {
        let index: Int
        let entry: DriveJob.Entry
        var id: Int { index }
    }

    /// A group for each folder, in the run's order, saying how many of its files are done, flagged where one failed.
    private static func groups(_ job: DriveJob) -> [FolderGroup<Line>] {
        var order: [String] = []
        var members: [String: [Line]] = [:]
        for i in job.entries.indices {
            let folder = (job.entries[i].id as NSString).deletingLastPathComponent
            if members[folder] == nil { order.append(folder) }
            members[folder, default: []].append(Line(index: i, entry: job.entries[i]))
        }
        return order.map { folder in
            let lines = members[folder] ?? []
            let failed = lines.contains { if case .failed = $0.entry.step { true } else { false } }
            let done = lines.filter { if case .done = $0.entry.step { true } else { false } }.count
            return FolderGroup(
                folder: folder, items: lines, trailing: UIText.Inspector.Backup.folderProgress(done, of: lines.count),
                trailingColour: done == lines.count ? Kit.Text.secondary : Kit.Text.tertiary, isFlagged: failed)
        }
    }

    var body: some View {
        let groups = Self.groups(job)
        let forms = ListNames.forms(in: groups, name: \.entry.title)
        return FolderGroups(groups: groups, openAtFirst: job.entries.count <= 10, folderName: folderName) { line in
            let entry = line.entry
            // Why it didn't go, right where it says so.
            let why: String? = if case .failed(let why) = entry.step { why } else { nil }
            ListRow(
                title: entry.title, titles: forms[line.index] ?? [], warning: why, trailing: StepLook.text(entry),
                trailingColour: StepLook.colour(entry.step),
                isQuiet: entry.step == .waiting
            ) {
                StepLook.icon(entry.step)
            }
            .help(why ?? "")
        }
    }
}

/// How a file in a run is drawn: a mark for where it's got, in the slot a tick has, a word for it, and a colour.
private enum StepLook {
    @ViewBuilder
    static func icon(_ step: DriveJob.Step) -> some View {
        switch step {
        case .waiting: Image(systemName: "circle.dotted").font(Kit.Font.detail).foregroundStyle(Kit.Text.quaternary)
        case .copying, .checking: Spinner(size: 11, tint: Kit.blue)
        case .done: Image(systemName: "checkmark").font(Kit.Font.caption.weight(.bold)).foregroundStyle(Kit.green)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").font(Kit.Font.caption).foregroundStyle(Kit.amber)
        case .stopped: Image(systemName: "pause.fill").font(Kit.Font.caption).foregroundStyle(Kit.Text.quaternary)
        }
    }

    static func text(_ entry: DriveJob.Entry) -> String {
        switch entry.step {
        case .waiting: formatBytes(entry.bytes)
        case .copying: UIText.Inspector.Backup.copying
        case .checking: UIText.Inspector.Backup.verifying
        case .done(let said): said
        case .failed: UIText.Inspector.Backup.failed
        case .stopped: UIText.Inspector.Backup.skipped
        }
    }

    static func colour(_ step: DriveJob.Step) -> Color {
        switch step {
        case .failed: Kit.amber
        case .done: Kit.Text.secondary
        default: Kit.Text.tertiary
        }
    }
}

/// The file it's on: the first half fills as it's copied, the second as the copy is read back and checked.
private struct FileBar: View {
    let job: DriveJob
    let index: Int
    let accent: Color

    var body: some View {
        ThinBar(fraction: fileShare(job.entries[index]), tint: accent)
            .overlay {
                if job.kind != .verify {
                    GeometryReader { g in
                        Rectangle().fill(.black.opacity(0.5)).frame(width: 1).offset(x: g.size.width / 2)
                    }
                }
            }
    }

    private func fileShare(_ entry: DriveJob.Entry) -> Double {
        let before = job.entries.prefix(index).reduce(UInt64(0)) { $0 &+ $1.bytes }
        let inFile = job.workDone &- min(job.workDone, before &* job.passes)
        return min(Double(inFile) / Double(max(entry.bytes &* job.passes, 1)), 1)
    }
}

/// Backup's bar under the inspector: the Move button, which says where to, and what to do first when it can't.
struct BackupBar: View {
    let model: AppModel

    /// The one to press: Move for files on this Mac, otherwise what fits what's picked on the drive.
    static func main(of actions: [AppModel.BackupAction]) -> AppModel.BackupAction? {
        actions.first { $0.kind == .move } ?? actions.first { $0.kind == .copyToMac } ?? actions.first { $0.kind == .verify }
    }

    var body: some View {
        let count = model.backup.items.count
        let main = Self.main(of: model.backupActions)
        VStack(alignment: .leading, spacing: Kit.Space.regular) {
            if let job = model.driveJob, job.isRunning {
                Button(UIText.Shared.stop) { job.stop.value = true }
                    .buttonStyle(SoftButton())
                    .frame(maxWidth: .infinity)
                BarSecondRow {}
            } else if let main {
                Button {
                    model.perform(main)
                } label: {
                    // At the button's size, as every bar button's words are; what doesn't fit is in the tooltip.
                    Text(main.blocked ?? main.title)
                        .lineLimit(1)
                }
                .buttonStyle(GoButton(moves: true))
                .disabled(main.blocked != nil || model.isCleaning)
                .help(main.blocked ?? "")
                BarSecondRow {
                    secondRow(main, count: count)
                }
            } else {
                Button(UIText.Shared.nothingSelected) {}
                    .disabled(true)
                    .buttonStyle(GoButton(moves: true))
                BarSecondRow {}
            }
        }
        .modifier(BarChrome())
    }

    private func secondRow(_ main: AppModel.BackupAction, count: Int) -> some View {
        HStack {
            if main.kind == .move, main.blocked == nil, main.files < count {
                Text(
                    UIText.Inspector.Backup.cantMove(count - main.files, to: model.backup.destination?.drive.name)
                )
                .font(Kit.Font.detail)
                .foregroundStyle(Kit.amber)
            }
            Spacer(minLength: Kit.Space.medium)
            Button(UIText.Shared.deselectAll) { Motion.animate(.snappy(duration: 0.2)) { model.clearBackup() } }
                .buttonStyle(.textLink)
                .disabled(model.isCleaning)
        }
    }
}

/// One action in the panel: what it does, for how many files and how much, or why it can't run now.
private struct ActionCard: View {
    let action: AppModel.BackupAction
    let enabled: Bool
    /// Why the big button can't run now, which it says itself: an action held up by the same thing doesn't say it again.
    let saidBelow: String?
    let run: () -> Void

    private var symbol: String {
        switch action.kind {
        case .move: "arrow.right.circle"
        case .copy: "doc.on.doc"
        case .keep: "pin"
        case .copyToMac: "arrow.left.circle"
        case .verify: "checkmark.shield"
        case .delete: "trash"
        }
    }

    var body: some View {
        let isOn = enabled && action.blocked == nil
        let blocked = action.blocked == saidBelow ? nil : action.blocked
        Button(action: run) {
            HStack(spacing: Kit.rowInset) {
                VStack(alignment: .leading, spacing: Kit.Space.tight) {
                    Text(action.title)
                        .font(Kit.Font.strong)
                        .foregroundStyle(action.kind == .delete ? Kit.red : Kit.Text.primary)
                    // How many only when it's not all of what's selected: the summary above says that.
                    if let line = blocked ?? (action.partial ? action.detail : nil) {
                        Text(line)
                            .font(Kit.Font.detail.monospacedDigit())
                            .foregroundStyle(blocked == nil ? Kit.Text.tertiary : Kit.amber)
                    }
                }
                Spacer(minLength: Kit.Space.medium)
                Image(systemName: symbol)
                    .font(Kit.Font.headline.weight(.regular))
                    .foregroundStyle(Kit.Text.tertiary)
            }
        }
        .buttonStyle(.card)
        .disabled(!isOn)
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
                Text(pair.readAt.map { UIText.Inspector.Backup.lastRead(LastUse.ago($0, now: Date())) } ?? UIText.Inspector.Backup.notReadYet)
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
                        Text(place.title(drive: pair.driveName))
                            .font(Kit.Font.detail)
                            .foregroundStyle(Kit.Text.secondary)
                        if place == .onlyMac {
                            Button(UIText.Inspector.Backup.select) { model.selectOnlyOnMac() }
                                .buttonStyle(.textLink(Kit.blue))
                                .disabled(model.isCleaning)
                                .help(UIText.Inspector.Backup.selectOnlyOnThisMacHelp)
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
