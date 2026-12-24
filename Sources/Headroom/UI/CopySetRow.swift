import SwiftUI

/// One set of copies, as a Free Up box is drawn: its tick in the set's colour, the space it takes again, where the copies are,
/// and a bar of the duplicates. Opened, it lists every copy, with the one to keep marked and any other a click away, and
/// three ways to take the others out: delete, hardlink, symlink.
struct CopySetRow: View {
    let model: AppModel
    let group: CopyGroup
    let scale: UInt64
    /// Shorter ways to write its title, worked out among the list's.
    let titles: [String]
    /// The pointer is on the set's row, head or copies.
    @State private var isHovered = false
    /// The same, for its copies to ask as the pointer leaves one.
    @State private var here = PointedAt()

    private var isOpen: Bool { model.copiesOpen.contains(group.id) }

    var body: some View {
        let state = model.duplicateTick(group)
        let colour = group.colour.swiftUI
        let isLit = isHovered || model.litCopyGroup.isLit(group.id) || model.listCursor.isLit(group.id)
        VStack(alignment: .leading, spacing: 0) {
            head(state, colour, isLit)
            if isOpen { inside(colour) }
        }
        .card(state.rowFill(colour, isLit: isLit || isOpen), hairline: false)
        .onHover { inside in
            isHovered = inside
            here.isInside = inside
            // Leaving puts out only this set's own light: going straight to the next set, its arrival can come first.
            if inside { model.pointAtCopyGroup(group) } else { model.stopPointing(atCopyGroup: group) }
        }
        .animation(.easeOut(duration: 0.14), value: isLit)
    }

    private func toggle() {
        model.dropCursor()
        Motion.animate(.snappy(duration: 0.18)) { model.toggleDuplicate(group) }
    }

    private func head(_ state: TickState, _ colour: Color, _ isLit: Bool) -> some View {
        BoxHead(title: group.title, titles: titles) {
            TickMark(state: state, color: colour, size: BoxInset.mark(large: true), isLit: isLit)
        } value: {
            BoxValue(text: formatBytes(group.back), isLarge: true)
        } line: {
            // Where the one that stays is comes first and is kept whole. Folders that don't fit are counted, not cut.
            FittedText(forms: details, font: FittedText.detail)
                .foregroundStyle(Kit.Text.tertiary)
        } accessory: {
            chevron
        } bar: {
            bar(colour, state: state, isLit: isLit)
                .padding(.top, 3)
        }
        .padding(.horizontal, BoxInset.edge(large: true))
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onTapGesture { toggle() }
        .help(UIText.Inspector.Copies.deleteDuplicatesHelp)
        // A click on the head ticks the set: said so to VoiceOver, with what its arrow does.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(state == .all ? .isSelected : [])
        .accessibilityAction { toggle() }
        .accessibilityActions {
            Button(isOpen ? UIText.Inspector.Copies.hideCopies : UIText.Inspector.Copies.showCopies) { model.toggleOpen(group) }
        }
    }

    private var chevron: some View {
        DisclosureButton(
            isOpen: isOpen, isLit: isHovered, help: (UIText.Inspector.Copies.hideCopies, UIText.Inspector.Copies.showCopies), width: BoxInset.arrow
        ) {
            model.toggleOpen(group)
        }
    }

    /// Every copy, each original first with its extra copies under it. A row of many files lists its folders instead.
    private var lines: [(node: UInt32, stays: Bool, opensSet: Bool)] {
        if group.files > 6 {
            return (group.homes.isEmpty ? [group.home] : group.homes).map { ($0, true, false) } + group.others.map { ($0, false, false) }
        }
        var out: [(UInt32, Bool, Bool)] = []
        for (i, set) in group.sets.enumerated() {
            out.append((set.keeper, true, i > 0))
            for extra in set.extras { out.append((extra, false, false)) }
        }
        return out
    }

    private func inside(_ colour: Color) -> some View {
        let shown = lines
        // Where each one is, said as the names around the ring say it, so a line and its name match, and so that no two
        // lines read the same.
        let places =
            model.tree.map { tree in
                CopiesMap.places(
                    shown.map { tree.nodes[Int($0.node)].has(NodeFlag.directory) ? $0.node : tree.nodes[Int($0.node)].parent }, in: tree, short: true)
            } ?? []
        // Names cut among those in the same folder, as every list cuts them: two copies in one folder differ in part of a name.
        let names =
            model.tree.map { tree in
                ListNames.forms(shown.map { tree.name($0.node) }, inFolders: shown.map { tree.path(tree.nodes[Int($0.node)].parent) ?? "" })
            } ?? []
        return VStack(alignment: .leading, spacing: Kit.Space.hairline) {
            ForEach(Array(shown.enumerated()), id: \.element.node) { at, line in
                CopyLine(
                    model: model, group: group, node: line.node, stays: line.stays, colour: colour, place: at < places.count ? places[at] : "",
                    names: at < names.count ? names[at] : [], set: here
                )
                .padding(.top, line.opensSet ? 6 : 0)
            }
            // What happens to every copy not marked Kept.
            HStack(spacing: Kit.Space.medium) {
                ForEach(AppModel.CopyAction.allCases, id: \.self) { action in
                    Button(action.title) { model.takeCopies(group, action) }
                        .buttonStyle(.pill(colour))
                        .disabled(model.isCleaning)
                        .help(Self.help[action] ?? "")
                }
            }
            .padding(.top, 7)
            // Under the copies' marks, past a copy's own edge.
            .padding(.leading, Kit.Space.regular)
        }
        // The copies' marks line up under the set's name, past its tick, less a copy's own edge.
        .padding(.leading, BoxInset.edge(large: true) + BoxInset.title(large: true) - Kit.Space.regular)
        .padding(.trailing, Kit.rowInset)
        .padding(.bottom, Kit.rowInset)
    }

    private var details: [String] {
        guard let tree = model.tree else { return [""] }
        return CopiesMap.summaryForms(of: group, in: tree)
    }

    private static let help: [AppModel.CopyAction: String] = [
        .delete: UIText.Inspector.Copies.deleteHelp,
        .hardlink: UIText.Inspector.Copies.hardlinkHelp,
        .symlink: UIText.Inspector.Copies.symlinkHelp,
    ]

    /// The extra copies, each to scale against the biggest row, as Free Up's bars show each thing in a box.
    private func bar(_ colour: Color, state: TickState, isLit: Bool) -> some View {
        let nodes = model.tree?.nodes
        let sizes = group.extras.map { node in nodes.map { $0[Int(node)].bytes } ?? 0 }
        return CopiesBar(sizes: sizes, scale: scale, colour: colour.opacity(state == .none ? (isLit ? 0.85 : 0.6) : 1))
    }
}

/// A set's extra copies as a bar, to scale against the biggest set: a piece for each copy big enough to see, with a gap
/// between, and the ones too small to see gathered in one piece at the end, so the whole is as long as what they take. One
/// shape, drawn as Free Up's box bars are.
private struct CopiesBar: View {
    let sizes: [UInt64]
    let scale: UInt64
    let colour: Color

    private static let height: CGFloat = 5
    private static let gap: CGFloat = 1.5

    var body: some View {
        Canvas { context, size in
            let total = sizes.reduce(UInt64(0), &+)
            let perByte = size.width / CGFloat(max(scale, 1))
            // Under 0.6% of the biggest set, as a box's bar gathers its small things.
            let least = UInt64(Double(scale) * 0.006)
            var pieces = sizes.filter { $0 >= least }
            let small = total &- pieces.reduce(UInt64(0), &+)
            if small > 0 { pieces.append(small) }
            var shape = Path()
            var at: UInt64 = 0
            for (i, bytes) in pieces.enumerated() {
                let x0 = CGFloat(at) * perByte
                at &+= bytes
                let x1 = CGFloat(at) * perByte - (i < pieces.count - 1 ? Self.gap : 0)
                let rect = CGRect(x: x0, y: (size.height - Self.height) / 2, width: max(x1 - x0, 1), height: Self.height)
                shape.addRoundedRect(in: rect, cornerSize: CGSize(width: Self.height / 2, height: Self.height / 2))
            }
            if at > 0, CGFloat(at) * perByte < 2 {
                // Too small to see at all: a dot, so the set still has a bar.
                shape = Path(roundedRect: CGRect(x: 0, y: 0, width: 2, height: Self.height), cornerRadius: 1)
            }
            context.fill(shape, with: .color(colour))
        }
        .frame(height: Self.height)
    }
}

/// One copy in an open set: where it is, its name there, when it changed and its size. Pointing at it makes it stand out on
/// the ring among its other copies. The one to keep is marked; a click on any other keeps that one instead, as radio buttons.
/// Not a `ListRow`: it's a choice of one, and the line under its name keeps the date and size whole while the name gives way.
private struct CopyLine: View {
    let model: AppModel
    let group: CopyGroup
    let node: UInt32
    let stays: Bool
    let colour: Color
    /// The folder it's in, or for a row of many files, the folder itself, said apart from the other lines' places.
    let place: String
    /// Its name, then shorter ways to write it.
    let names: [String]
    /// Whether the pointer is still on the set's row, for when it leaves this line.
    let set: PointedAt
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 9) {
            Circle()
                .strokeBorder(colour, lineWidth: 1.5)
                .background(Circle().fill(stays ? colour : colour.opacity(isHovered ? 0.4 : 0)))
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Kit.Space.small) {
                    FittedText(forms: ListNames.folderForms(place), font: FittedText.title)
                        .foregroundStyle(Kit.Text.primary)
                    // The one that stays is marked; any other says it can be, under the pointer. The whole line is the choice.
                    // Its room is kept on every line, so the line doesn't change as the pointer passes. Beside the folder, so
                    // the name under it has the whole width.
                    PillLabel(
                        text: stays ? UIText.Inspector.Copies.kept : UIText.Inspector.Copies.keepThis, tint: stays ? colour : nil,
                        prominence: .tinted
                    )
                    .opacity(stays || isHovered ? 1 : 0)
                    .accessibilityHidden(!stays)
                }
                // A long name gives way; its date and size are what tell the copies apart, so every form has them whole.
                FittedText(forms: said, font: FittedText.detail)
                    .foregroundStyle(Kit.Text.tertiary)
            }
        }
        .padding(.horizontal, Kit.Space.regular)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: Kit.Radius.row, style: .continuous).fill(isHovered ? Kit.Fill.hover : .clear))
        .contentShape(Rectangle())
        .onHover { inside in
            isHovered = inside
            // Off this copy, the whole set lights again while the pointer's still on it, unless something else is lit by now.
            if inside { model.pointAtCopy(node, of: group) } else { model.stopPointing(atCopy: node, of: group, stillOnSet: set.isInside) }
        }
        // The whole line is the choice, not just the words that appear on it.
        .onTapGesture { keep() }
        .help(wholePlace)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(stays ? [.isSelected] : [.isButton])
        .accessibilityAction(named: UIText.Inspector.Copies.keepThis) { keep() }
    }

    private func keep() {
        guard !stays else { return }
        Motion.animate(.snappy(duration: 0.2)) { model.keepCopy(node, of: group) }
    }

    /// The whole path the short place stands for, shown when the pointer rests on the line.
    private var wholePlace: String {
        guard let tree = model.tree else { return place }
        let n = tree.nodes[Int(node)]
        return tree.friendlyPath(n.has(NodeFlag.directory) ? node : n.parent)
    }

    /// Its name with its date and size, then the same with shorter names. A folder's: how many files and how much.
    private var said: [String] {
        guard let tree = model.tree else { return [""] }
        let n = tree.nodes[Int(node)]
        if n.has(NodeFlag.directory) {
            let files = (group.keepers + group.extras).filter { tree.nodes[Int($0)].parent == node }
            let bytes = files.reduce(UInt64(0)) { $0 &+ tree.nodes[Int($1)].bytes }
            return [UIText.Inspector.Copies.folderFiles(files.count, formatBytes(bytes))]
        }
        let when = Date(timeIntervalSince1970: TimeInterval(n.modTime)).formatted(.dateTime.day().month(.abbreviated).year().locale(Titles.locale))
        let facts = UIText.Inspector.Copies.copyFacts(when, formatBytes(n.bytes))
        return (names.isEmpty ? [tree.name(node)] : names).map { $0 + facts }
    }
}
