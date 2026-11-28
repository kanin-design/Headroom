import SwiftUI

/// One category: a heading in its own colour that opens to the things in it. The things are what get ticked.
struct BoxView: View {
    let model: AppModel
    let box: Box
    let scale: UInt64
    var nested = false
    @State private var isHovered = false
    @State private var hoveredRow: WinRow?

    var body: some View {
        if box.isOneThing, let row = box.rows.first {
            ThingRow(model: model, row: row, color: box.color, box: box, scale: scale)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                head
                if isOpen { inside }
            }
        }
    }

    private var isOpen: Bool { model.openBoxes.contains(box.id) }
    private var showsAll: Bool { model.boxesListedInFull.contains(box.id) }
    private var color: Color { box.color.swiftUI }
    private var isLit: Bool {
        isHovered || model.litBox.isLit(box.id) || model.cursorRow == box.id || (model.recommendedHot && !box.recommended.isEmpty)
    }

    private var thing: NamedThing {
        let model = model, box = box
        return NamedThing(nodes: box.rows.flatMap(\.nodes), title: box.title, toggle: { model.toggle(box) })
    }

    private var head: some View {
        let state = model.rowStates[box.id] ?? .none
        // Worked out once for the heading: its size, its line and its button all ask.
        let short = state == .none ? nil : model.shortfall(of: box)
        return BoxHead(title: box.title, isLarge: !nested) {
            // A category is a heading that opens, in its own colour. What's ticked is the things inside it.
            DisclosureChevron(isOpen: isOpen, isLarge: !nested)
                .foregroundStyle(color.opacity(isLit || isOpen ? 1 : 0.8))
                .frame(width: BoxInset.mark(large: !nested), height: BoxInset.mark(large: !nested))
        } value: {
            if state != .none {
                // Something in here is selected: all of it, or part. The same tick as the things inside, small.
                TickMark(state: state, color: color, size: nested ? 11 : 12)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
            }
            size(state, short)
        } line: {
            detail(state, short)
        } accessory: {
            if short != nil {
                Button(UIText.Inspector.FreeUp.includeOtherCopies) {
                    Motion.animate(.snappy(duration: 0.2)) { model.includeOtherCopies(of: box) }
                }
                .buttonStyle(.pill(nil, size: .small))
                .help(UIText.Inspector.FreeUp.includeOtherCopiesHelp)
            }
        } bar: {
            if !box.isShortlist {
                BoxBar(
                    model: model, box: box, scale: scale, height: nested ? 3 : 5, isLit: isLit,
                    hovered: { row in
                        guard hoveredRow?.id != row?.id else { return }
                        hoveredRow = row
                        if isHovered { model.point(at: box, row: row) }
                    }
                )
                .padding(.top, Kit.Space.hairline)
            }
        }
        .padding(.leading, BoxInset.edge(large: !nested))
        .padding(.trailing, Kit.rowInset)
        .padding(.vertical, nested ? Kit.Space.medium : 7)
        .card(state.rowFill(color, isLit: isLit), hairline: false)
        .contentShape(Rectangle())
        .onHover { inside in
            isHovered = inside
            // What the box points at is itself, or the thing in its bar under the pointer. Going straight to the next box,
            // its arrival can come first: leaving puts out only this box's own.
            if inside { model.point(at: box) } else { model.stopPointing(at: hoveredRow?.id ?? box.id) }
        }
        .onTapGesture { openOrClose() }
        // A click on the box opens it: said so to VoiceOver, with what its button does.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isOpen ? UIText.VoiceOver.boxOpen : UIText.VoiceOver.boxClosed)
        .accessibilityAction { openOrClose() }
        .accessibilityActions {
            if !box.isShortlist {
                Button((model.rowStates[box.id] ?? .none) == .all ? UIText.Inspector.FreeUp.deselectAllInBox : UIText.Inspector.FreeUp.selectAllInBox)
                {
                    model.toggle(box)
                }
            }
            if short != nil { Button(UIText.Inspector.FreeUp.includeOtherCopies) { model.includeOtherCopies(of: box) } }
        }
        .named(thing, in: model)
        .animation(.easeOut(duration: 0.14), value: isLit)
    }

    private func openOrClose() {
        Motion.animate(.snappy(duration: 0.2)) {
            if isOpen { model.openBoxes.remove(box.id) } else { model.openBoxes.insert(box.id) }
        }
    }

    @ViewBuilder
    private func size(_ state: TickState, _ short: (real: UInt64, wanted: UInt64)?) -> some View {
        if let short {
            BoxValue(text: UIText.Inspector.FreeUp.sizeOf(formatBytes(short.real), formatBytes(short.wanted)), isLarge: !nested, colour: Kit.amber)
        } else if state == .some {
            // What's ticked, and of what's only partly ticked, what really goes.
            let part = box.rows.reduce(UInt64(0)) { sum, row in
                switch model.rowStates[row.id] ?? .none {
                case .all: sum &+ row.gain
                case .some: sum &+ min(model.planNumbers.byItem[row.id] ?? 0, row.gain)
                case .none: sum
                }
            }
            BoxValue(
                text: box.isShortlist ? formatBytes(part) : UIText.Inspector.FreeUp.sizeOf(formatBytes(part), formatBytes(box.bytes)),
                isLarge: !nested)
        } else if !box.isShortlist {
            BoxValue(text: formatBytes(box.bytes), isLarge: !nested)
        }
    }

    @ViewBuilder
    private func detail(_ state: TickState, _ short: (real: UInt64, wanted: UInt64)?) -> some View {
        if let row = hoveredRow {
            Text(
                "\(Text(row.title).foregroundStyle(Kit.Text.primary))\(Text(UIText.Inspector.FreeUp.sizeAfterName(formatBytes(row.gain))).foregroundStyle(Kit.Text.tertiary))"
            )
            .font(Kit.Font.detail)
            .lineLimit(1)
            .truncationMode(.middle)
        } else if short != nil {
            Text(UIText.Inspector.FreeUp.otherCopiesRemain)
                .font(Kit.Font.detail.weight(.medium))
                .foregroundStyle(Kit.amber)
                .lineLimit(1)
        } else if let note = box.note {
            Text(note)
                .font(Kit.Font.detail.weight(.medium))
                .foregroundStyle(Kit.amber)
                .lineLimit(1)
        } else {
            Text(box.detail)
                .font(Kit.Font.detail)
                .foregroundStyle(Kit.Text.tertiary)
                .lineLimit(1)
        }
    }

    /// Everything in the category at once, said in so many words, for when that's what you mean. It skips what's in use.
    private var selectAll: some View {
        let all = (model.rowStates[box.id] ?? .none) == .all
        return HStack {
            Spacer(minLength: 0)
            Button(all ? UIText.Inspector.FreeUp.deselectAllInBox : UIText.Inspector.FreeUp.selectAllInBox) {
                Motion.animate(.snappy(duration: 0.18)) { model.toggle(box) }
            }
            .buttonStyle(.textLink)
            .help(box.rowsATickTakes.count < box.rows.count ? UIText.Inspector.FreeUp.skipsHelp : "")
        }
        .padding(.trailing, Kit.rowInset)
        .padding(.top, Kit.Space.hairline)
        .padding(.bottom, Kit.Space.tight)
    }

    @ViewBuilder
    private var inside: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !box.kids.isEmpty {
                let most = max(box.kids.map(\.bytes).max() ?? 1, 1)
                ForEach(box.kids) { kid in
                    BoxView(model: model, box: kid, scale: most, nested: true)
                }
            } else {
                if box.rows.count > 1, !box.isShortlist { selectAll }
                let limit = showsAll ? box.rows.count : 10
                let shown = Array(box.rows.prefix(limit))
                let forms = ListNames.forms(shown.map(\.title))
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, row in
                    ThingRow(model: model, row: row, color: box.color, box: box, titles: forms[index])
                }
                if box.rows.count > limit {
                    let rest = box.rows.dropFirst(limit)
                    Button(UIText.Inspector.moreWithSize(rest.count, formatBytes(rest.reduce(UInt64(0)) { $0 &+ $1.gain }))) {
                        Motion.animate(.snappy(duration: 0.2)) { _ = model.boxesListedInFull.insert(box.id) }
                    }
                    .buttonStyle(.textLink)
                    // Under the things' titles: past a thing's own edge, its tick and the room after it.
                    .padding(.leading, BoxInset.edge(large: false) + BoxInset.title(large: false))
                    .padding(.vertical, Kit.Space.small)
                }
            }
        }
        // The things start where the box's arrow ends: a thing's tick, past its own edge, comes right after the arrow's slot.
        .padding(.leading, BoxInset.edge(large: !nested) + BoxInset.mark(large: !nested) - BoxInset.edge(large: false))
        .padding(.top, Kit.Space.hairline)
        .padding(.bottom, 3)
    }
}

/// How big a box is, to scale with the others, and what it's made of. Each piece is one thing in it: point at one to see where it
/// is on the ring, and click it to take just that.
struct BoxBar: View {
    let model: AppModel
    let box: Box
    let scale: UInt64
    let height: CGFloat
    let isLit: Bool
    let hovered: (WinRow?) -> Void

    private struct Piece {
        var row: WinRow?
        var rows: [WinRow]
        var start: CGFloat
        var end: CGFloat
    }

    private var pieces: [Piece] {
        let total = max(box.bytes, 1)
        let least = UInt64(Double(scale) * 0.006)
        var out: [Piece] = []
        var at: UInt64 = 0
        var small: [WinRow] = []
        for row in box.rows {
            if row.gain >= least {
                let end = at &+ row.gain
                out.append(Piece(row: row, rows: [row], start: CGFloat(Double(at) / Double(total)), end: CGFloat(Double(end) / Double(total))))
                at = end
            } else {
                small.append(row)
            }
        }
        if !small.isEmpty { out.append(Piece(row: nil, rows: small, start: CGFloat(Double(at) / Double(total)), end: 1)) }
        return out
    }

    var body: some View {
        GeometryReader { g in
            let width = max(g.size.width * CGFloat(Double(box.bytes) / Double(max(scale, 1))), 3)
            let list = pieces
            let color = box.color.swiftUI
            let states = model.rowStates
            // What's pointed at in the panel, or else what the pointer on the ring lights: asked row by row, so only the bar
            // that holds it is drawn again.
            let pointing = model.pointing?.id
            let hotRows = Set(list.compactMap { $0.row?.id }.filter { pointing != nil ? $0 == pointing : model.litRow.isLit($0) })
            Canvas { context, size in
                let top = (size.height - height) / 2
                let whole = Path(roundedRect: CGRect(x: 0, y: top, width: width, height: height), cornerRadius: height / 2)
                context.clip(to: whole)
                var stripes = Path()
                var selected = Path()
                for piece in list {
                    let x0 = piece.start * width, x1 = max(piece.end * width - (piece.end < 1 ? 1 : 0), x0 + 1)
                    let rect = CGRect(x: x0, y: top, width: x1 - x0, height: height)
                    let on = piece.rows.allSatisfy { states[$0.id] == .all }
                    if on {
                        selected.addRect(rect)
                    } else {
                        let hot = piece.row.map { hotRows.contains($0.id) } ?? false
                        context.fill(Path(rect), with: .color(color.opacity(hot ? 1 : (isLit ? 0.92 : 0.62))))
                    }
                }
                if !selected.isEmpty {
                    context.fill(selected, with: .color(color.opacity(0.2)))
                    var x = -height - 7
                    while x < width + height {
                        stripes.move(to: CGPoint(x: x, y: top + height))
                        stripes.addLine(to: CGPoint(x: x + height, y: top))
                        x += 7
                    }
                    context.drawLayer { layer in
                        layer.clip(to: selected)
                        layer.stroke(stripes, with: .color(color), lineWidth: 3.2)
                    }
                }
            }
            .shadow(color: color.opacity(isLit ? 0.55 : 0), radius: isLit ? 5 : 0)
            // Only the bar as drawn: the empty room after it is the box's, and a click there opens the box as a click on
            // the rest of it does.
            .contentShape(Path(CGRect(x: 0, y: 0, width: width, height: g.size.height)))
            .onContinuousHover { phase in
                switch phase {
                case .active(let at):
                    hovered(piece(at: at.x, in: width, of: list)?.row)
                case .ended:
                    hovered(nil)
                }
            }
            .onTapGesture { location in
                // A piece of the bar takes one thing; the small ones gathered at its end are taken with the box.
                if let row = piece(at: location.x, in: width, of: list)?.row {
                    Motion.animate(.snappy(duration: 0.18)) { model.toggle(row) }
                } else {
                    Motion.animate(.snappy(duration: 0.18)) { model.toggle(box) }
                }
            }
        }
        .frame(height: height + 9)
    }

    private func piece(at x: CGFloat, in width: CGFloat, of list: [Piece]) -> Piece? {
        guard x >= 0, x <= width, width > 0 else { return nil }
        let share = x / width
        return list.first { share >= $0.start && share <= $0.end }
    }
}

extension AppModel {
    /// Selecting something in a box can give back less than it looks, when another copy of the files stays behind: what it
    /// really frees, and what it looks like it frees. Nil when it frees what it looks like.
    func shortfall(of box: Box) -> (real: UInt64, wanted: UInt64)? {
        let planned = box.rows.filter { (rowStates[$0.id] ?? .none) != .none }
        let wanted = planned.reduce(UInt64(0)) { $0 &+ $1.gain }
        let shared = planned.filter { !$0.otherCopies.isEmpty }
        let promised = shared.reduce(UInt64(0)) { $0 &+ $1.gain }
        let got = shared.reduce(UInt64(0)) { $0 &+ (planNumbers.byItem[$1.id] ?? 0) &+ (planNumbers.byItem[PlanItem.otherCopyID(of: $1.id)] ?? 0) }
        guard promised > 0, Double(got) < Double(promised) * 0.9 else { return nil }
        return (wanted &- (promised &- got), wanted)
    }
}
