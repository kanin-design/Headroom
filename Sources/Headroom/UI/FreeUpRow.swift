import AppKit
import SwiftUI

/// One thing: a series, an app, a folder. Inside an open box it's a small row. Given a `scale`, it's a box of its own.
struct ThingRow: View {
    let model: AppModel
    let row: WinRow
    let color: Lab
    var box: Box? = nil
    var scale: UInt64? = nil
    /// Shorter ways to write its title, worked out among the list's.
    var titles: [String] = []
    @State private var isHovered = false

    private var isLarge: Bool { scale != nil }
    private var isOpen: Bool { model.expandedRow == row.id }
    private var isLit: Bool { isHovered || model.litRow.isLit(row.id) || (box.map { model.listCursor.isLit(ListStop.id(of: row, in: $0)) } ?? false) }

    var body: some View {
        let state = model.rowStates[row.id] ?? .none
        let tint = color.swiftUI
        VStack(alignment: .leading, spacing: Kit.Space.small) {
            BoxHead(title: row.title, titles: titles, app: row.appPath, isLarge: isLarge) {
                leading(state, tint)
            } value: {
                number(state)
            } line: {
                lineUnderName(state)
            } accessory: {
                // Opened, what can be done has a place of its own; otherwise it's laid over the line, under the pointer.
                if isOpen { actions(state) }
                if row.hasContents { chevron }
            } bar: {
                if let scale, let box {
                    BoxBar(model: model, box: box, scale: scale, height: 5, isLit: isLit, hovered: { _ in })
                        .padding(.top, Kit.Space.hairline)
                }
            }
            // A click anywhere on the row ticks it: said so to VoiceOver on the row's head, with what the pointer shows.
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(row.isPlannable ? .isButton : [])
            .accessibilityAddTraits(state == .all ? .isSelected : [])
            .accessibilityAction { toggle() }
            .accessibilityActions { spokenActions }
            if state != .none, let title = row.otherCopiesTitle { otherCopyRow(title, tint) }
            if state != .none, let title = row.alsoTitle { alsoRow(title, tint) }
            extra
            if isOpen { details(tint) }
        }
        .padding(.leading, BoxInset.edge(large: isLarge))
        // The sizes in an open box end where the box's own does.
        .padding(.trailing, Kit.rowInset)
        .padding(.vertical, isLarge ? 7 : Kit.Space.medium)
        .card(state.rowFill(tint, isLit: isLit, small: !isLarge), hairline: false, radius: isLarge ? Kit.Radius.card : Kit.Radius.row)
        .contentShape(Rectangle())
        .help(row.detail)
        .onHover { inside in
            isHovered = inside
            // Going straight from one row to the next, the next one's arrival can come first: leaving puts out only this
            // row's own light.
            if let box {
                if inside { model.point(at: box, row: row) } else { model.stopPointing(at: row.id) }
            } else if inside {
                model.light(row.nodes)
            } else {
                model.letGo(of: row.nodes)
            }
        }
        .onTapGesture { toggle() }
        .named(thing, in: model)
        .animation(.easeOut(duration: 0.14), value: isLit)
    }

    private func toggle() {
        model.dropCursor()
        if row.isPlannable { Motion.animate(.snappy(duration: 0.18)) { model.toggle(row) } }
    }

    /// The line under the name. Under the pointer, what can be done is laid over its end, which fades under the buttons: the
    /// line keeps its room and the row its height, so nothing moves as the pointer passes.
    private func lineUnderName(_ state: TickState) -> some View {
        let shows = isHovered && !isOpen
        return
            line
            .frame(maxWidth: .infinity, alignment: .leading)
            .mask {
                HStack(spacing: 0) {
                    Rectangle()
                    if shows {
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: Kit.Space.large)
                        // As wide as the buttons, laid out as they are.
                        actions(state).hidden()
                    }
                }
            }
            .overlay(alignment: .trailing) {
                if shows { actions(state) }
            }
    }

    /// What the buttons under the pointer do, for VoiceOver, which can't point.
    @ViewBuilder
    private var spokenActions: some View {
        if row.hasContents {
            Button(isOpen ? UIText.Inspector.FreeUp.hideContents : UIText.Inspector.FreeUp.showContents) { model.toggleExpanded(row) }
        }
        if model.plan.item(row.id)?.isMove == true {
            Button(UIText.Inspector.FreeUp.trashInstead) { model.setStep(.trash, for: row.id) }
        } else {
            ForEach(moveDisks, id: \.self) { disk in Button(Self.moveTitle(disk)) { model.planMove(row, to: disk) } }
        }
        if row.isPlannable { Button(UIText.Inspector.FreeUp.keep) { model.keep(row) } }
    }

    /// The other disks a move can go to: a move is one thing going to one place.
    private var moveDisks: [AppModel.DiskChoice] {
        row.action == .trash && row.nodes.count == 1 ? (model.tree?.path(row.nodes[0]).map(model.otherDisks) ?? []) : []
    }

    private static func moveTitle(_ disk: AppModel.DiskChoice) -> String {
        disk.isPluggedIn ? UIText.Shared.moveTo(disk.name) : UIText.Inspector.FreeUp.moveToNotConnected(disk.name)
    }

    private var thing: NamedThing {
        let model = model, row = row
        return NamedThing(nodes: row.nodes, title: row.title, toggle: row.isPlannable ? { model.toggle(row) } : nil)
    }

    @ViewBuilder
    private var line: some View {
        if case .move(let folder)? = model.plan.item(row.id)?.step {
            // Moves are blue in this app, as Backup's are: they keep the files, somewhere else.
            Text(UIText.Inspector.FreeUp.movesTo(Self.shortPlace(folder)))
                .font(Kit.Font.detail.weight(.medium))
                .foregroundStyle(Kit.blue)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(DiskTree.friendly(folder))
        } else if let note = row.inUse ?? row.otherCopiesCaution.map({ _ in UIText.Inspector.FreeUp.maySeed }) {
            Text(note)
                .font(Kit.Font.detail.weight(.medium))
                .foregroundStyle(Kit.amber)
                .lineLimit(1)
        } else if !row.subtitle.isEmpty {
            Text(row.subtitle)
                .font(Kit.Font.detail)
                .foregroundStyle(Kit.Text.tertiary)
                .lineLimit(isOpen ? nil : 1)
                .fixedSize(horizontal: false, vertical: isOpen)
        }
    }

    /// A folder by its last name or two, the way you'd say where something went: `Backup`, `Archive/Films`.
    private static func shortPlace(_ folder: String) -> String {
        var parts = DiskTree.friendly(folder).split(separator: "/").map(String.init)
        if parts.first == "Volumes", parts.count > 1 { parts.removeFirst() }
        if parts.first == "~", parts.count > 1 { parts.removeFirst() }
        return parts.isEmpty ? DiskTree.friendly(folder) : parts.suffix(2).joined(separator: "/")
    }

    /// See it for yourself, send it somewhere else instead of the Trash, or keep it.
    @ViewBuilder
    private func actions(_ state: TickState) -> some View {
        HStack(spacing: Kit.Space.small) {
            let disks = moveDisks
            if model.plan.item(row.id)?.isMove == true {
                small(UIText.Inspector.FreeUp.trashInstead) { model.setStep(.trash, for: row.id) }
            } else if disks.count == 1, let disk = disks.first, disk.isPluggedIn {
                small(UIText.Shared.moveTo(disk.name)) { model.planMove(row, to: disk) }
                    .help(UIText.Inspector.FreeUp.copyVerifyThenTrash(disk.name))
            } else if !disks.isEmpty {
                Menu {
                    ForEach(disks, id: \.self) { disk in
                        Button(Self.moveTitle(disk)) { model.planMove(row, to: disk) }
                    }
                    if disks.contains(where: { !$0.isPluggedIn }) {
                        Divider()
                        Button(UIText.Inspector.FreeUp.forgetDisksNotConnected) { model.forgetDisksAway() }
                    }
                } label: {
                    PillLabel(text: UIText.Inspector.FreeUp.move)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            if row.isPlannable { small(UIText.Inspector.FreeUp.keep) { model.keep(row) }.help(UIText.Inspector.FreeUp.keepHelp) }
        }
    }

    /// Always there on a row that opens, so you can see that it does. The tick is the row; this is what's inside it.
    private var chevron: some View {
        DisclosureButton(
            isOpen: isOpen, isLit: isHovered, help: (UIText.Inspector.FreeUp.hideContents, UIText.Inspector.FreeUp.showContents),
            width: BoxInset.arrow
        ) {
            model.toggleExpanded(row)
        }
    }

    private func small(_ text: String, _ action: @escaping () -> Void) -> some View {
        Button(text) {
            Motion.animate(.snappy(duration: 0.2)) { action() }
        }
        .buttonStyle(.pill(nil, size: .small))
    }

    private func number(_ state: TickState) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            // A selected series whose files are also held somewhere else gives nothing back. Better to say so right here.
            if state != .none, !row.otherCopies.isEmpty, model.plan.covers(row.otherCopiesPath ?? "") == false {
                BoxValue(
                    text: UIText.Inspector.FreeUp.sizeOf(
                        row.bytes < 1_000_000 ? UIText.Inspector.FreeUp.zeroBytes : formatBytes(row.bytes), formatBytes(row.paperBytes)),
                    isLarge: isLarge,
                    colour: Kit.amber)
            } else {
                BoxValue(text: formatBytes(row.gain), isLarge: isLarge)
                if row.otherCopies.isEmpty, row.paperBytes > row.bytes, Double(row.bytes) < Double(row.paperBytes) * 0.9 {
                    Text(UIText.Inspector.FreeUp.ofRowSize(formatBytes(row.paperBytes)))
                        .font(Kit.Font.caption.monospacedDigit())
                        .foregroundStyle(Kit.amber.opacity(0.85))
                }
            }
        }
    }

    @ViewBuilder
    private func leading(_ state: TickState, _ tint: Color) -> some View {
        switch row.action {
        case .trash, .uninstall, .emptyTrash: TickMark(state: state, color: tint, size: BoxInset.mark(large: isLarge), isLit: isLit)
        case .restart: symbol("arrow.clockwise.circle")
        case .softwareUpdate: symbol("arrow.down.circle")
        case .openApp: symbol("arrow.up.forward.app")
        case .command: symbol("terminal")
        case .info: symbol("info.circle")
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(Kit.Font.headline.weight(.medium))
            .foregroundStyle(Kit.Text.secondary)
            // In the tick's slot, so its title lines up with the ticked rows'.
            .frame(width: BoxInset.mark(large: isLarge), height: BoxInset.mark(large: isLarge))
    }

    /// The other copy has its own tick, because taking it has its own cost: it stops sharing.
    private func otherCopyRow(_ title: String, _ tint: Color) -> some View {
        let on = model.plan.covers(row.otherCopiesPath ?? "")
        return choice(title, note: row.otherCopiesNote, isOn: on, tint: tint) { model.toggleOtherCopies(of: row) }
    }

    private func alsoRow(_ title: String, _ tint: Color) -> some View {
        choice(title, note: row.alsoNote, isOn: model.plan.item(PlanItem.dataID(of: row.id)) != nil, tint: tint) { model.toggleAlso(of: row) }
    }

    /// Not a `ListRow`: a choice under a row, whose note is said whole, on as many lines as it needs.
    private func choice(_ title: String, note: String?, isOn: Bool, tint: Color, _ action: @escaping () -> Void) -> some View {
        Button {
            Motion.animate(.snappy(duration: 0.2)) { action() }
        } label: {
            HStack(alignment: .top, spacing: 7) {
                TickMark(isOn, color: tint)
                    .padding(.top, Kit.Space.hairline)
                VStack(alignment: .leading, spacing: Kit.Space.hairline) {
                    Text(title)
                        .font(Kit.Font.name)
                        .foregroundStyle(Kit.Text.primary)
                    if let note {
                        Text(note)
                            .font(Kit.Font.detail)
                            .foregroundStyle(Kit.Text.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: Kit.Space.tight)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, BoxInset.title(large: isLarge))
    }

    @ViewBuilder
    private var extra: some View {
        switch row.action {
        case .softwareUpdate:
            Button(UIText.Inspector.FreeUp.openSoftwareUpdate) { model.openSoftwareUpdate() }
                .buttonStyle(.pill)
                .padding(.leading, BoxInset.title(large: isLarge))
        case .openApp:
            if let id = row.bundleID {
                Button(UIText.Inspector.FreeUp.openApp(row.openAppName ?? row.title)) { model.openApp(bundleID: id) }
                    .buttonStyle(.pill)
                    .padding(.leading, BoxInset.title(large: isLarge))
            }
        case .command:
            if let command = row.command { CommandChip(command: command).padding(.leading, BoxInset.title(large: isLarge)) }
        default:
            EmptyView()
        }
    }

    private func details(_ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: Kit.Space.medium) {
            Text(row.detail)
                .font(Kit.Font.detail)
                .foregroundStyle(Kit.Text.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let command = row.command, row.action != .command {
                HStack(spacing: 5) {
                    Text(UIText.Inspector.FreeUp.orRun)
                        .font(Kit.Font.caption)
                        .foregroundStyle(Kit.Text.tertiary)
                    CommandChip(command: command)
                }
            }
            if row.nodes.count == 1 || row.previewPath != nil, let node = row.nodes.first {
                Button(UIText.Shared.showInFinder) { model.reveal(node) }
                    .buttonStyle(.pill)
            }
            InnerList(model: model, nodes: model.innerNodes(of: row), tint: tint)
            if !row.extraPaths.isEmpty { LooseList(model: model, row: row, tint: tint) }
        }
        .padding(.leading, BoxInset.title(large: isLarge))
        .padding(.top, Kit.Space.tight)
    }
}

private struct CommandChip: View {
    let command: String

    var body: some View {
        Button {
            AppModel.clipboard.clearContents()
            AppModel.clipboard.setString(command, forType: .string)
        } label: {
            HStack(spacing: 5) {
                Text(command)
                    .font(Kit.Font.caption)
                    .fontDesign(.monospaced)
                Image(systemName: "doc.on.doc")
                    .font(Kit.Font.caption)
            }
            .foregroundStyle(Kit.Text.secondary)
            .padding(.horizontal, Kit.Space.regular)
            .padding(.vertical, Kit.Space.small)
            .background(RoundedRectangle(cornerRadius: Kit.Radius.small, style: .continuous).fill(Kit.Fill.control))
        }
        .buttonStyle(.plain)
        .help(UIText.Inspector.FreeUp.copyCommand)
    }
}
