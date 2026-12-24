import AppKit
import SwiftUI

/// What's selected for Backup: a ring of how much of it frees space on the Mac, what it comes to, where it goes and the room
/// left there, who picked it, what else can be done with it, then the files by folder. What it frees is said only when that's
/// less than what's selected. Moving it turns this card into the run's, in the same place.
struct BackupSelectionCard<Actions: View, Content: View>: View {
    let model: AppModel
    let summary: BackupSummary
    /// Each selected file's agent, for those an agent picked.
    let agents: [String]
    /// What's in the way of moving them, or some of them, to the drive as it is.
    let warning: String?
    @ViewBuilder let actions: () -> Actions
    @ViewBuilder let content: () -> Content

    var body: some View {
        let share = summary.bytes == 0 ? 1 : min(Double(summary.frees) / Double(summary.bytes), 1)
        RingCard(title: UIText.Inspector.selectedTitle(formatBytes(summary.bytes))) {
            CardRing(fraction: share, upTo: 1, accent: Kit.blue, text: "\(summary.files)")
                .help(UIText.Inspector.Backup.selectedCount(summary.files))
        } lines: {
            if formatBytes(summary.frees) != formatBytes(summary.bytes) {
                CardLine(text: freesText(summary.frees, on: model.sourceName.inText))
            }
            if let warning { CardLine(text: warning, colour: Kit.amber) }
            if let destination = model.backup.destination {
                let drive = model.connected(destination.drive)
                RoomBar(
                    place: UIText.Inspector.Backup.place(destination.title, BackupPaths.macFolder), shortPlace: destination.title,
                    capacity: drive?.capacity ?? 0,
                    free: drive?.free ?? 0,
                    adds: summary.bytes,
                    // More than fits leaves nothing to say here: the warning says what it needs.
                    trailing: drive.map { $0.free > summary.bytes ? UIText.Inspector.freeAfter(formatBytes($0.free &- summary.bytes)) : "" }
                        ?? UIText.Shared.notConnected,
                    trailingColour: drive == nil ? Kit.amber : Kit.Text.tertiary)
            }
            if let chip = AgentChip(agents: agents, of: summary.files) { chip }
        } content: {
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
            actions()
            Divider().overlay(Kit.Fill.hairline)
            content()
                .padding(.horizontal, -Kit.rowInset)
        }
    }
}

/// What's picked on the drive's half, as the Mac's selection is shown: a ring of how much of it isn't on this Mac, what it
/// comes to, and this Mac's room for what copying it back would add, what can be done with it, then the files by folder.
struct DriveSelectionCard<Actions: View, Content: View>: View {
    let model: AppModel
    let files: [DriveFile]
    let driveName: String
    @ViewBuilder let actions: () -> Actions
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
                    ? UIText.Inspector.Backup.allOnToo(model.sourceName.inText)
                    : (away.count == files.count && away.count > 1
                        ? UIText.Inspector.Backup.noneOn(model.sourceName.inText)
                        : UIText.Inspector.Backup.notOn(model.sourceName.inText, away.count)))
            // Only when copying back would add something here.
            if awayBytes > 0 {
                let free = model.shownFree ?? 0
                RoomBar(
                    icon: "internaldrive.fill", place: model.sourceName.title, capacity: model.shownCapacity, free: free, adds: awayBytes,
                    trailing: UIText.Inspector.freeAfter(formatBytes(free &- min(free, awayBytes))))
            }
        } content: {
            actions()
            Divider().overlay(Kit.Fill.hairline)
            content()
                .padding(.horizontal, -Kit.rowInset)
        }
    }
}

/// A file picked for Backup, on either half, as the list shows it.
struct BackupPick: Identifiable {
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
struct BackupPickList: View {
    let picks: [BackupPick]
    let enabled: Bool
    /// Whether a folder starts open: decided as the list starts, not as it grows.
    let openAtFirst: Bool
    let deselect: ([BackupPick]) -> Void
    /// How a folder is named: as a path you'd say, unless something better is given.
    var folderName: (String) -> String = { DiskTree.friendly($0) }

    /// A group for each folder, biggest first, and in each the biggest file first.
    private static func groups(_ picks: [BackupPick]) -> [FolderGroup<BackupPick>] {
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
                    if let keep = pick.keep { Button(UIText.Inspector.Backup.keepOn(SourceName(of: pick.path).inAction), action: keep) }
                }
            })
    }
}
