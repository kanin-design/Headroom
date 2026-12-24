import SwiftUI

/// A short stack of boxes, what you'd miss least on top. Each box selects a whole section, and the ring wears the same colours:
/// one set of data, shown two ways.
struct FreeUpPanel: View {
    let model: AppModel

    var body: some View {
        let boxes = model.boxes
        // The bars say how much each box can free from here, to scale with each other. What can't be ticked has none.
        let scale = max(boxes.filter(\.hasTick).map(\.bytes).max() ?? 1, 1)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Kit.Space.hairline) {
                    if model.view == .changes { ChangesList(model: model) }
                    FreeUpTopCard(model: model)
                    NeedsALook(model: model)
                    RecommendedButton(model: model)
                    ForEach(boxes) { box in
                        BoxView(model: model, box: box, scale: scale)
                            .id(box.id)
                    }
                    // Without access the disk isn't read, and Other actions can still be there: the way to the rest goes under them.
                    if boxes.isEmpty || !model.hasFullAccess { emptyState }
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

    @ViewBuilder
    private var emptyState: some View {
        // With nothing read, there's no knowing what could go.
        if model.hasFullAccess {
            EmptyNote(
                title: model.focus == 0 ? UIText.Inspector.FreeUp.noSuggestions : UIText.Inspector.FreeUp.noSuggestionsHere,
                detail: UIText.Inspector.FreeUp.pointAndPressSpace)
        } else {
            AccessNote(model: model)
        }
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

/// One click for what's safe without a second thought: caches not in use, and junk. Nothing is ticked until it's pressed, and
/// pointing at it shows what it would take, in the list and on the ring.
private struct RecommendedButton: View {
    let model: AppModel

    var body: some View {
        let rows = model.recommendedLeft
        if !rows.isEmpty, !model.isCleaning {
            Button {
                model.selectRecommended()
            } label: {
                // Its mark and its words over the boxes' ticks and titles.
                HStack(spacing: BoxInset.gap(large: true)) {
                    Image(systemName: "sparkles")
                        .font(Kit.Font.label)
                        .frame(width: BoxInset.mark(large: true))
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
