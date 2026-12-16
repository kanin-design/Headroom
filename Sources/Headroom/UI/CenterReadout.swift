import AppKit
import SwiftUI

/// The middle of the ring, in a view tree of its own. What it says changes with the pointer, many times a second, and a
/// change anywhere in the window's own tree has SwiftUI go over the whole window (about 3.5 ms on this window, measured);
/// here it goes over these few lines. The window places it; the pointer goes straight through it.
struct CenterIsland: NSViewRepresentable {
    let model: AppModel

    /// The room the middle has in a ring of this radius.
    static func diameter(in ring: RingGeometry) -> CGFloat { ring.radius * CGFloat(RingLayout.hole) * 2 * 0.86 }

    func makeNSView(context: Context) -> NSView {
        Island(CenterReadout(model: model))
    }

    func updateNSView(_ view: NSView, context: Context) {}

    /// The window says how big the middle is; what it shows never does.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

/// The middle of the ring: the one number that matters, until you point at something else. It fills the room it's given.
private struct CenterReadout: View {
    let model: AppModel

    var body: some View {
        GeometryReader { geometry in
            content(size: min(geometry.size.width, geometry.size.height))
                .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }

    private func content(size: CGFloat) -> some View {
        Group {
            if let hover = model.hoverShown {
                hoverContent(hover, size: size)
            } else if model.focus == 0, let pair = model.pair, pair.tree === model.tree {
                pairContent(pair, size: size)
            } else if model.focus != 0, let tree = model.tree {
                folderContent(tree, size: size)
            } else if model.view == .changes, model.changeUsesHistory || model.changeTotal > 0 {
                changesContent(size: size)
            } else if model.view == .copies, model.mode == .freeUp, model.copies != nil {
                copiesContent(size: size)
            } else {
                diskContent(size: size)
            }
        }
        .frame(width: size, height: size)
        .multilineTextAlignment(.center)
    }

    /// Every state puts its parts in the same places (`CentreGrid`), so nothing moves with the pointer or with what's
    /// written: the icon, the name's room, the number and the lines under it are each placed on their own.
    private func slots<Above: View, Below: View>(
        _ size: CGFloat, icon: CentreIcon? = nil, number: some View,
        @ViewBuilder above: () -> Above, @ViewBuilder below: () -> Below
    ) -> some View {
        let g = CentreGrid(u: size), mid = size / 2
        return ZStack {
            if let icon {
                CentreIconView(icon: icon, size: g.icon)
                    .position(x: mid, y: mid + g.iconY)
            }
            // The name sits on the number, as the lines under it hang from it: one line just above it, a second above that.
            above()
                .frame(width: g.width, height: g.titleHeight, alignment: .bottom)
                .position(x: mid, y: mid + g.titleY)
            number
                .frame(height: g.numberHeight)
                .position(x: mid, y: mid)
            below()
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: g.lineWidth, height: g.belowHeight, alignment: .top)
                .position(x: mid, y: mid + g.belowTop + g.belowHeight / 2)
        }
        .frame(width: size, height: size)
    }

    /// `about` is the thing the number is about: its digits roll when that thing changes size, and just change when the
    /// number is about something else.
    private func bigNumber(_ bytes: UInt64, size: CGFloat, color: Color = .white, text: String? = nil, about: AnyHashable) -> some View {
        // Changes has a sign in front, so its number keeps room for one whatever it shows.
        SunburstNumber(
            text ?? formatBytes(bytes), size: bytes, diameter: size, color: color,
            widest: model.view == .changes ? "−8.88 MB" : "8.88 MB", about: about)
    }

    /// Free space is on screen from the first frame, because the disk itself reports it.
    @ViewBuilder
    private func diskContent(size: CGFloat) -> some View {
        // Nothing until the disk is known, so the first frame doesn't roll up from zero.
        if let free = model.shownFree {
            let capacity = model.shownCapacity
            let planning = model.planNumbers.total >= 1_000_000 && model.mode == .freeUp
            let preview = free &+ model.planNumbers.total
            let usedShare = 1 - Double(free) / Double(max(capacity, 1))
            // No icon and no name: the disk selector names the disk, so the middle says only what's free.
            slots(size, number: bigNumber(planning ? preview : free, size: size, color: planning ? Kit.green : .white, about: "free")) {
                EmptyView()
            } below: {
                VStack(spacing: CentreGrid(u: size).lineGap) {
                    Text(planning ? UIText.Middle.freeAfterCleaning : UIText.Middle.freeOfDisk(formatBytes(capacity)))
                        .font(.system(size: CentreGrid(u: size).detail, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                    if let pointing = model.pointing, model.mode == .freeUp {
                        pointingLine(pointing, size: size)
                    } else if planning {
                        Text(UIText.Middle.cleaningAdds(formatBytes(model.planNumbers.total)))
                            .font(.system(size: CentreGrid(u: size).caption, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Kit.green.opacity(0.8))
                    } else if let delta = sinceLast(free) {
                        deltaCapsule(delta, size: size)
                    } else {
                        Text(UIText.Middle.diskFull(String(format: "%.0f", usedShare * 100)))
                            .font(.system(size: CentreGrid(u: size).caption, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.36))
                    }
                }
            }
        }
    }

    /// With the drive beside it, the middle says what the folder holds on the Mac, and on the drive under it.
    private func pairContent(_ pair: PairPicture, size: CGFloat) -> some View {
        // With something selected, the middle says how much, as Free Up says what cleaning frees.
        let picked = model.backup.items.count + model.driveSelection.count
        let pickedBytes = model.backupBytes &+ model.driveSelection.reduce(UInt64(0)) { $0 &+ $1.bytes }
        let blue = Kit.blue
        return slots(
            size,
            number: bigNumber(
                picked > 0 ? pickedBytes : pair.macBytes, size: size, color: picked > 0 ? blue : .white,
                about: picked > 0 ? "picked" : "on this Mac")
        ) {
            // At the top of the disk, no name: the disk selector names it, as on the Map.
            if pair.realFolder != 0 {
                let forms = model.bareTree.map { CentreNames.forms(of: pair.realFolder, in: $0, name: $0.name) } ?? []
                CentreName(forms: forms.first == pair.folderName ? forms : [pair.folderName], u: size, opacity: 0.92)
            }
        } below: {
            VStack(spacing: CentreGrid(u: size).lineGap) {
                Text(picked > 0 ? UIText.Middle.backupSelected(picked) : UIText.Middle.onThisMac)
                    .font(.system(size: CentreGrid(u: size).detail, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                Text(
                    picked > 0
                        ? UIText.Middle.macSideSize(formatBytes(pair.macBytes))
                        : UIText.Middle.driveSideSize(formatBytes(pair.driveBytes), pair.driveName)
                )
                .font(.system(size: CentreGrid(u: size).caption, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.36))
            }
        }
    }

    /// What changed, in the Changes view's colours: grown, shrunk, or gone untouched.
    private func changeColour(shrank: Bool) -> Color {
        if model.changeWindow.isUntouched { return Palette.untouched.swiftUI }
        return shrank ? Palette.cool.swiftUI : Palette.grew.swiftUI
    }

    /// In Copies the middle says how much the duplicates take, in white as free space is. Pointing at a set in the inspector says
    /// that set's, in its colour, as Free Up does for a box.
    private func copiesContent(size: CGFloat) -> some View {
        let groups = model.copyGroupsHere
        let hot = model.pointedCopyGroup.flatMap { id in groups.first { $0.id == id } }
        let back = hot.map { $0.kind == .duplicate ? $0.back : $0.size } ?? groups.reduce(UInt64(0)) { $0 &+ $1.back }
        let colour = hot?.colour.swiftUI ?? .white
        return slots(size, number: bigNumber(back, size: size, color: colour, about: hot?.id ?? "duplicates")) {
            EmptyView()
        } below: {
            VStack(spacing: CentreGrid(u: size).lineGap) {
                Text(hot.map(\.title) ?? (model.copiesReading ? UIText.Middle.inDuplicatesSoFar : UIText.Middle.inDuplicates))
                    .font(.system(size: CentreGrid(u: size).detail, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                if let hot {
                    let outside = model.copiesOutside(hot)
                    Text(
                        outside > 0
                            ? UIText.Middle.copiesOutside(outside) : hot.kind == .duplicate ? UIText.Middle.reclaimable : UIText.Middle.noExtraSpace
                    )
                    .font(.system(size: CentreGrid(u: size).caption, weight: .medium))
                    .foregroundStyle(colour.opacity(0.8))
                }
            }
        }
    }

    /// In Changes the middle says how much free space changed, from the scan it compares with, or else how much was
    /// touched, going by file dates.
    private func changesContent(size: CGFloat) -> some View {
        let window = model.changeWindow
        let when = window == .lastScan ? UIText.Middle.sinceLastScan : UIText.Middle.inTheLast(window.title)
        let history = model.changeUsesHistory
        // `changeTotal` counts down from free space when comparing with history, and up from what was touched otherwise.
        let change = history ? -model.changeTotal : model.changeTotal
        let colour = history ? (change < 0 ? Palette.grew.swiftUI : (change > 0 ? Palette.cool.swiftUI : .white)) : .white
        let amount = formatBytes(UInt64(abs(change)))
        let text = !history || change == 0 ? amount : (change < 0 ? UIText.Middle.freeSpaceDown(amount) : UIText.Middle.freeSpaceUp(amount))
        return slots(size, number: bigNumber(UInt64(abs(change)), size: size, color: colour, text: text, about: "changed")) {
            EmptyView()
        } below: {
            VStack(spacing: CentreGrid(u: size).lineGap) {
                // Against an earlier scan, when that was: "free space since 17 Nov", as the spec has it.
                let since = model.changeSince.isEmpty ? when : model.changeSince
                Text(
                    window.isUntouched
                        ? UIText.Middle.untouched(window.span) : history ? UIText.Middle.freeSpace(since) : UIText.Middle.modified(when)
                )
                .font(.system(size: CentreGrid(u: size).detail, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                if !history {
                    Text(UIText.Middle.byDateModified)
                        .font(.system(size: CentreGrid(u: size).caption, weight: .medium))
                        .foregroundStyle(.white.opacity(0.36))
                }
            }
        }
    }

    /// What you're pointing at in the panel, in its own colour.
    private func pointingLine(_ pointing: Pointing, size: CGFloat) -> some View {
        Text(UIText.Middle.pointingInFreeUp(pointing.title, formatBytes(pointing.bytes)))
            .font(.system(size: CentreGrid(u: size).caption, weight: .semibold).monospacedDigit())
            .foregroundStyle(pointing.color.swiftUI)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    /// How much free space has changed since a day or so ago, once there's a history to compare with.
    private func sinceLast(_ free: UInt64) -> (delta: Int64, label: String)? {
        guard model.history.count >= 2 else { return nil }
        let now = Date()
        let day: TimeInterval = 86_400
        let older = model.history.dropLast().last { now.timeIntervalSince($0.date) >= day * 0.6 }
        guard let older else { return nil }
        let delta = Int64(bitPattern: free) - Int64(bitPattern: older.free)
        guard abs(delta) >= 500_000_000 else { return nil }
        let hours = now.timeIntervalSince(older.date) / 3600
        let amount = formatBytes(UInt64(abs(delta)))
        let line =
            hours < 36
            ? UIText.Middle.freeChangeSinceYesterday(amount)
            : (hours < 24 * 9
                ? UIText.Middle.freeChangeInDays(amount, Int(hours / 24)) : UIText.Middle.freeChangeInWeeks(amount, Int(hours / 24 / 7)))
        return (delta, line)
    }

    /// The arrow is a letter of the line, in its size, so the line keeps to the middle's three sizes.
    private func deltaCapsule(_ info: (delta: Int64, label: String), size: CGFloat) -> some View {
        let down = info.delta < 0
        let arrow = Image(systemName: down ? "arrow.down" : "arrow.up")
        return Text("\(arrow) \(info.label)")
            .font(.system(size: CentreGrid(u: size).caption, weight: .semibold).monospacedDigit())
            .foregroundStyle(down ? Color(red: 1, green: 0.58, blue: 0.48) : Kit.green)
    }

    private func folderContent(_ tree: DiskTree, size: CGFloat) -> some View {
        let moved = tree.movedBytes(inside: model.focus)
        return slots(size, icon: model.centreIcon(model.focus), number: bigNumber(tree.bytesHere(model.focus), size: size, about: model.focus)) {
            CentreName(forms: CentreNames.forms(of: model.focus, in: tree, name: model.displayName), u: size, opacity: 0.92, goesBack: true)
        } below: {
            VStack(spacing: CentreGrid(u: size).lineGap) {
                Text(tree.isStillGrowing(model.focus) ? UIText.Middle.soFar : side(tree) ?? shareOfDisk(tree))
                    .font(.system(size: CentreGrid(u: size).detail, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                if moved > 0 {
                    Text(UIText.Middle.moved(formatBytes(moved)))
                        .font(.system(size: CentreGrid(u: size).caption, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.36))
                }
            }
        }
    }

    /// On one side of both disks, which side: the picture is of two disks, so it has no share of one.
    private func side(_ tree: DiskTree) -> String? {
        guard let pair = model.pair, pair.tree === tree else { return nil }
        return pair.isOnDrive(model.focus) ? UIText.Middle.onDrive(pair.driveName) : UIText.Middle.onThisMac
    }

    private func shareOfDisk(_ tree: DiskTree) -> String {
        let percent = Double(tree.bytesHere(model.focus)) / Double(max(tree.capacityBytes, 1)) * 100
        return UIText.Middle.shareOfDisk(percent >= 10 ? String(format: "%.0f%%", percent) : String(format: "%.1f%%", percent))
    }

    private func hoverContent(_ hover: HoverInfo, size: CGFloat) -> some View {
        slots(size, icon: hover.icon, number: bigNumber(hover.bytes, size: size, about: [AnyHashable(hover.node), AnyHashable(hover.title)])) {
            CentreName(forms: hover.titles.isEmpty ? [hover.title] : hover.titles, u: size, opacity: 0.95)
        } below: {
            hoverLine(hover, size: size)
        }
    }

    /// The line under the size: its other paths, what changed, when it was last used, or its share.
    @ViewBuilder
    private func hoverLine(_ hover: HoverInfo, size: CGFloat) -> some View {
        Group {
            if let links = hover.links {
                Text(links)
                    .font(.system(size: CentreGrid(u: size).status, weight: .semibold))
                    .foregroundStyle(Kit.amber)
                    .lineLimit(2)
            } else if !hover.note.isEmpty {
                // In Changes the line says what changed, in the view's own colours. When it says when something was last
                // used, it looks as it does on the map.
                let saysChange = model.view == .changes && !hover.tellsUse
                Text(hover.note)
                    .font(.system(size: CentreGrid(u: size).status, weight: saysChange ? .semibold : .medium))
                    .foregroundStyle(saysChange ? changeColour(shrank: hover.shrank) : .white.opacity(0.72))
            } else if !hover.share.isEmpty {
                Text(hover.share)
                    .font(.system(size: CentreGrid(u: size).status, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
    }
}
