import SwiftUI

/// A short stack of boxes, what you'd miss least on top. Each box selects a whole section, and the ring wears the same colours:
/// one set of data, shown two ways.
struct FreeUpPanel: View {
    let model: AppModel

    var body: some View {
        let boxes = model.boxes
        // The shortlist's total isn't a suggestion, so it doesn't set the scale of the bars.
        let scale = max(boxes.filter { !$0.isShortlist }.map(\.bytes).max() ?? 1, 1)
        let others = model.shownRows.filter { !$0.isPlannable }
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Kit.Space.hairline) {
                    FreeUpTopCard(model: model)
                    NeedsALook(model: model)
                    RecommendedButton(model: model)
                    ForEach(boxes) { box in
                        BoxView(model: model, box: box, scale: scale)
                            .id(box.id)
                    }
                    if boxes.isEmpty { emptyState }
                    if !others.isEmpty {
                        TuckedAway(
                            model: model, title: UIText.Inspector.FreeUp.otherActions, promise: UIText.Inspector.FreeUp.doneOutsideHeadroom,
                            rows: others
                        ).padding(
                            .top, Kit.Space.regular)
                    }
                    keptLink
                }
                .padding(Kit.panelInset)
            }
            .scrollEdgeEffectStyle(.soft, for: .all)
            .scrollIndicators(.never)
            .keepsItsPlace("freeUp", in: model)
            .onChange(of: model.hotBox) { _, id in
                // A turn later. `Motion.animate` lays the window out there and then, and in the middle of the layout this change
                // is part of, that held the pointer up: 9 to 14 stalls over 16 ms in ten seconds over the ring, 3 to 5 this way.
                if let id { Task { @MainActor in Motion.animate(.snappy(duration: 0.2)) { proxy.scrollTo(id) } } }
            }
        }
    }

    private var emptyState: some View {
        // With nothing read, there's no knowing what could go.
        EmptyNote(
            title: !model.hasFullAccess
                ? UIText.Shared.needsFullDiskAccess
                : model.focus == 0 ? UIText.Inspector.FreeUp.noSuggestions : UIText.Inspector.FreeUp.noSuggestionsHere,
            detail: model.hasFullAccess ? UIText.Inspector.FreeUp.pointAndPressSpace : nil)
    }

    @ViewBuilder
    private var keptLink: some View {
        let kept = model.plan.kept
        if !kept.isEmpty {
            Fold(title: UIText.Inspector.FreeUp.kept, count: "\(kept.count)", isOpen: model.fold("kept")) {
                ForEach(kept.prefix(KeptLine.most)) { kept in
                    KeptLine(title: kept.title) { model.stopKeeping(kept.id) }
                }
                if kept.count > KeptLine.most { KeptLine.more(kept.count - KeptLine.most) }
            }
            .padding(.top, Kit.Space.regular)
        }
    }
}

/// What the last look found, right where you'd see it before pressing Clean, with what you can do about it.
/// One click for what's safe without a second thought: caches not in use, and junk. Nothing is ticked until it's pressed, and
/// pointing at it shows what it would take, in the list and on the ring.
private struct RecommendedButton: View {
    let model: AppModel

    var body: some View {
        let rows = model.recommendedLeft
        if !rows.isEmpty, !model.isCleaning {
            Button {
                Motion.animate(.snappy(duration: 0.2)) { model.selectRecommended() }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "sparkles")
                        .font(Kit.Font.label)
                    Text(UIText.Inspector.FreeUp.selectRecommended)
                        .font(Kit.Font.strong)
                    Spacer(minLength: Kit.Space.small)
                    Text(formatBytes(rows.reduce(UInt64(0)) { $0 &+ $1.aTickFrees }))
                        .font(Kit.Font.strong.monospacedDigit())
                }
                .foregroundStyle(Kit.green)
            }
            .buttonStyle(.card(Kit.green))
            .onHover { inside in model.pointAtRecommended(inside) }
            .help(UIText.Inspector.FreeUp.recommendedHelp)
            .padding(.bottom, Kit.Space.medium)
        }
    }
}

/// What can't be ticked, folded away until it's wanted.
private struct TuckedAway: View {
    let model: AppModel
    let title: String
    let promise: String
    let rows: [WinRow]

    var body: some View {
        Fold(
            title: title, count: UIText.Inspector.FreeUp.otherActionsCount(rows.count),
            trailing: formatBytes(rows.reduce(UInt64(0)) { $0 &+ $1.gain }), help: promise, isOpen: model.fold("other")
        ) {
            let forms = ListNames.forms(rows.map(\.title))
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    ThingRow(model: model, row: row, color: Palette.Box.other, titles: forms[index])
                }
            }
        }
    }
}
