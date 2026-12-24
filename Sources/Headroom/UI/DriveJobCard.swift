import AppKit
import SwiftUI

/// A run as it goes, on the same card as what was selected: the whole of it as a ring that fills, how far and how fast, what's
/// been freed, the drive filling as files land, the file it's on with its copy and its check as one bar of two halves, and
/// every file by folder with what became of it. Afterwards, how it ended and what needs a look.
struct DriveJobCard: View {
    let model: AppModel
    let job: DriveJob

    private var accent: Color {
        if job.isRunning { return Kit.blue }
        if job.failedCount > 0 { return Kit.amber }
        return job.endedEarly ? Kit.Text.secondary : Kit.green
    }

    /// How it ended, in the middle of the ring.
    private var mark: String { job.failedCount > 0 ? "exclamationmark" : job.endedEarly ? "stop.fill" : "checkmark" }

    var body: some View {
        RingCard(title: job.isRunning ? job.title : job.summary) {
            if job.isRunning {
                CardRing(fraction: job.fraction, accent: accent) {
                    CardRingText(text: UIText.Inspector.progressPercent(Int(job.fraction * 100)))
                        .contentTransition(.numericText(value: job.fraction))
                }
            } else {
                CardRing(ended: accent, symbol: mark)
            }
        } lines: {
            CardLine(text: job.status)
            if job.kind == .move, job.released > 0 { originals }
            if let room = job.room {
                // Afterwards, the drive's own count of what's free, which knows what its blocks took.
                let after = job.isRunning ? nil : model.backup.destination.flatMap { model.connected($0.drive) }.map(\.free)
                RoomBar(
                    place: room.place, shortPlace: room.shortPlace, capacity: room.capacity, free: room.free, adds: job.totalBytes,
                    landed: job.landed,
                    trailing: UIText.Inspector.Backup.free(formatBytes(after ?? room.free &- min(room.free, job.landed))))
            }
            if let agent = job.agent { AgentChip(name: agent) }
        } content: {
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
                    FileBar(job: job, accent: accent)
                }
            }
            Divider().overlay(Kit.Fill.hairline)
            JobList(job: job, folderName: { folder in model.shownFolder(folder) })
                .padding(.horizontal, -Kit.rowInset)
            // Stop is the button under the inspector while it runs.
            if !job.isRunning {
                HStack(spacing: Kit.Space.medium) {
                    Button(UIText.Inspector.Backup.done) { model.dismissDriveJob() }
                        .buttonStyle(.pill)
                    if let waiting {
                        Button(UIText.Shared.undo) { model.undoClean() }
                            .buttonStyle(.pill)
                        Button(waiting.includesOldTrash ? UIText.BottomBar.emptyTrash : UIText.BottomBar.deletePermanently) { model.emptyNow() }
                            .buttonStyle(.pill(Kit.red))
                    }
                }
            }
        }
    }

    /// What's in the Trash and waiting for a word, once a move that put something there is over.
    private var waiting: AfterClean? {
        guard !job.isRunning, let after = model.afterClean, after.state == .waiting, after.holds(job) else { return nil }
        return after
    }

    /// Where the originals are: in the Trash, which frees nothing until it's emptied.
    @ViewBuilder
    private var originals: some View {
        if let freed = job.freed {
            CardLine(text: UIText.Inspector.Backup.freed(formatBytes(freed), on: job.source.inText))
        } else if !job.isRunning, model.afterClean?.isEmptying == true {
            CardLine(text: UIText.Inspector.FreeUp.emptyingTheTrash)
        } else {
            CardLine(text: UIText.Inspector.FreeUp.inTheTrash(formatBytes(waiting?.bytes ?? job.released)))
            if !job.isRunning {
                CardNote(text: UIText.Inspector.FreeUp.notFreedUntilEmptied) {
                    Button(UIText.Inspector.FreeUp.openTrash) { model.openTrash() }
                        .buttonStyle(.textLink)
                }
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
            let done = lines.count { if case .done = $0.entry.step { true } else { false } }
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
    let accent: Color

    var body: some View {
        ThinBar(fraction: job.fileFraction, tint: accent)
            .overlay {
                if job.passes == 2 {
                    GeometryReader { g in
                        Rectangle().fill(.black.opacity(0.5)).frame(width: 1).offset(x: g.size.width / 2)
                    }
                }
            }
    }
}
