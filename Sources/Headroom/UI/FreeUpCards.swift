import SwiftUI

/// The card at the top of Free Up's list, and Copies': what's selected while nothing runs, how a clean is going while it does,
/// and how it ended. The same ring card Backup has, in Free Up's green, so the two modes read alike.
struct FreeUpTopCard: View {
    let model: AppModel
    /// The room under it, when there is a card.
    private let gap = Kit.Space.regular

    var body: some View {
        if let progress = model.cleanProgress {
            CleaningCard(progress: progress, title: model.driveJob?.isRunning == true ? progress.title : UIText.Inspector.FreeUp.cleaning).padding(
                .bottom, gap)
        } else if let after = model.afterClean {
            AfterCleanCard(model: model, after: after).padding(.bottom, gap)
        } else if !model.plan.isEmpty {
            FreeUpSelectionCard(model: model).padding(.bottom, gap)
        }
    }
}

/// While it cleans: how far, as a ring, what it's on, and for a move, the file being copied as a bar.
private struct CleaningCard: View {
    let progress: CleanProgress
    /// Cleaning, or for a move to a drive that's running while Free Up is on screen, the move's own name.
    let title: String

    private var share: Double {
        guard progress.total > 0 else { return 0 }
        var share = Double(progress.done) / Double(progress.total)
        if progress.bytesTotal > 0 { share += Double(progress.bytesDone) / Double(progress.bytesTotal) / Double(progress.total) }
        return min(share, 1)
    }

    var body: some View {
        RingCard(title: title) {
            if progress.total > 0 {
                CardRing(fraction: share, accent: Kit.green, text: UIText.Inspector.progressPercent(Int(share * 100)))
            } else {
                CardRing(fraction: 0, accent: Kit.green, spins: true) { EmptyView() }
            }
        } lines: {
            CardLine(
                text: progress.total > 0
                    ? (progress.title != title
                        ? UIText.Inspector.FreeUp.cleaningProgress(progress.done, of: progress.total, progress.title)
                        : UIText.Inspector.FreeUp.cleaningProgress(progress.done, of: progress.total))
                    : progress.title)
        } content: {
            if progress.bytesTotal > 0 {
                ThinBar(fraction: Double(progress.bytesDone) / Double(progress.bytesTotal), tint: Kit.green)
            }
        }
    }
}

/// After a clean: what's in the Trash, waiting for your word in the bar below; then the Trash being emptied; then what that
/// gave back.
private struct AfterCleanCard: View {
    let model: AppModel
    let after: AfterClean

    var body: some View {
        switch after.state {
        case .waiting:
            RingCard(title: UIText.Inspector.FreeUp.inTheTrash(formatBytes(after.bytes))) {
                CardRing(ended: after.failed > 0 ? Kit.amber : Kit.green, symbol: after.failed > 0 ? "exclamationmark" : "checkmark")
            } lines: {
                CardNote(
                    text: after.includesOldTrash && after.oldTrashBytes > 0
                        ? UIText.Inspector.FreeUp.includesOldTrash(formatBytes(after.oldTrashBytes))
                        : UIText.Inspector.FreeUp.notFreedUntilEmptied
                ) {
                    Button(UIText.Inspector.FreeUp.openTrash) { model.openTrash() }
                        .buttonStyle(.textLink)
                }
                if after.failed > 0 { CardLine(text: UIText.Inspector.FreeUp.couldntBeMoved(after.failed), colour: Kit.amber) }
                if after.heldBack > 0 { CardLine(text: UIText.Inspector.FreeUp.skipped(after.heldBack)) }
                if !model.plan.isEmpty { CardLine(text: UIText.Inspector.FreeUp.stillSelected(model.plan.count)) }
            }
        case .emptying:
            RingCard(title: UIText.Inspector.FreeUp.emptyingTheTrash) {
                CardRing(fraction: 0, accent: Kit.green, spins: true) { EmptyView() }
            } lines: {
                CardLine(text: UIText.Inspector.FreeUp.toFree(formatBytes(after.bytes)))
            }
        case .done(let got):
            RingCard(title: UIText.Inspector.FreeUp.freed(formatBytes(got))) {
                CardRing(ended: after.notDeleted > 0 ? Kit.amber : Kit.green, symbol: after.notDeleted > 0 ? "exclamationmark" : "checkmark")
            } lines: {
                if after.notDeleted > 0 {
                    CardNote(
                        text: UIText.Inspector.FreeUp.leftInTheTrash(after.notDeleted),
                        colour: Kit.amber
                    ) {
                        Button(UIText.Inspector.FreeUp.openTrash) { model.openTrash() }
                            .buttonStyle(.textLink)
                    }
                }
                if Double(got) < Double(after.bytes) * 0.93 {
                    CardLine(
                        text:
                            UIText.Inspector.FreeUp.stillHeld(formatBytes(after.bytes &- min(after.bytes, got))),
                        wraps: true)
                }
            }
        }
    }
}

/// What's selected in Free Up, as Backup's selection is shown: a ring of how much of it really frees space, with what frees
/// less because another copy stays in amber, what it comes to, the disk's room after, and who picked it. What it frees is said
/// only when that's less than what's selected. The boxes below are the list.
private struct FreeUpSelectionCard: View {
    let model: AppModel

    var body: some View {
        let items = model.plan.items
        let frees = model.cleanFrees, held = model.bytes(of: model.heldBackItems)
        let bytes = max(items.reduce(UInt64(0)) { $0 &+ $1.lastKnownBytes }, frees &+ held)
        let share = bytes == 0 ? 1 : min(Double(frees) / Double(bytes), 1)
        let short = model.boxes.filter { model.shortfall(of: $0) != nil }
        let diskName = model.sourceName.inText
        RingCard(title: UIText.Inspector.selectedTitle(formatBytes(bytes))) {
            CardRing(fraction: share, upTo: 1, accent: Kit.green, text: "\(items.count)")
                .help(UIText.Inspector.FreeUp.selectedCount(items.count))
        } lines: {
            if formatBytes(frees) != formatBytes(bytes) { CardLine(text: freesText(frees, on: diskName)) }
            if held > 0 { CardLine(text: UIText.Inspector.FreeUp.heldBack(formatBytes(held)), colour: Kit.amber) }
            if let free = model.shownFree, model.shownCapacity > 0 {
                RoomBar(
                    icon: model.volume?.isBoot == false ? "externaldrive.fill" : "internaldrive.fill",
                    place: model.volume?.shownName ?? UIText.Shared.disk,
                    capacity: model.shownCapacity, free: free, adds: frees, frees: true,
                    trailing: UIText.Inspector.freeAfter(formatBytes(free &+ frees)), accent: Kit.green)
            }
            if let chip = AgentChip(agents: items.compactMap(\.agent), of: items.count) { chip }
        } content: {
            if !short.isEmpty {
                CardNote(text: UIText.Inspector.FreeUp.otherCopiesRemain, colour: Kit.amber, symbol: "exclamationmark.triangle.fill") {
                    Button(UIText.Inspector.FreeUp.includeOtherCopies) {
                        Motion.animate(.snappy(duration: 0.2)) { for box in short { model.includeOtherCopies(of: box) } }
                    }
                    .buttonStyle(.pill(nil, size: .small))
                    .disabled(model.isCleaning)
                    .help(UIText.Inspector.FreeUp.includeOtherCopiesHelp)
                }
            }
        }
    }
}
