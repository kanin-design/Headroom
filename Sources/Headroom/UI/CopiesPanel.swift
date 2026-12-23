import SwiftUI

/// Copies in the inspector, made like Free Up: a short stack of rows, one for each set of copies, each in the colour its copies
/// wear on the ring, so the list is the legend. A tick sends the extra copies to the Trash with the next clean, and the copy that
/// stays is named. What takes no extra room, other names and clones, and the aliases, is folded away under it. Like every list
/// in the inspector, it follows the folder you're in.
struct CopiesPanel: View {
    let model: AppModel

    var body: some View {
        let groups = model.copyGroupsHere
        let sets = groups.filter { $0.kind == .duplicate }
        let once = groups.filter { $0.kind == .sameFile || $0.kind == .sharedCopy }
        let aliases = groups.filter { $0.kind == .alias || $0.kind == .broken }
        let scale = max(sets.map(\.back).max() ?? 1, 1)
        ScrollView {
            VStack(alignment: .leading, spacing: Kit.Space.hairline) {
                // The button at the bottom cleans all that's selected, so what that is shows here as it does in Free Up.
                FreeUpTopCard(model: model)
                NeedsALook(model: model)
                if model.hasFullAccess {
                    summary(sets)
                        .padding(.horizontal, Kit.rowInset)
                        .padding(.top, 3)
                        .padding(.bottom, 9)
                } else {
                    AccessNote(model: model)
                }
                let shown = model.copySetsListed
                let forms = ListNames.forms(shown.map(\.title))
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, set in
                    CopySetRow(model: model, group: set, scale: scale, titles: forms[index])
                        .id(set.id)
                }
                if sets.count > shown.count {
                    MoreLine(text: UIText.Inspector.moreSmaller(sets.count - shown.count))
                        .padding(.horizontal, Kit.rowInset)
                        .padding(.bottom, Kit.Space.small)
                }
                if !once.isEmpty {
                    Folded(
                        model: model, id: "links", title: UIText.Inspector.Copies.hardlinksAndClones, groups: once,
                        total: once.reduce(UInt64(0)) { $0 &+ $1.size }
                    )
                    .padding(.top, Kit.Space.regular)
                }
                if !aliases.isEmpty {
                    Folded(model: model, id: "symlinks", title: UIText.Inspector.Copies.symlinks, groups: aliases, total: nil)
                        .padding(.top, once.isEmpty ? Kit.Space.regular : Kit.Space.tight)
                }
            }
            .padding(Kit.panelInset)
        }
        .scrollEdgeEffectStyle(.soft, for: .all)
        .scrollIndicators(.never)
        .keepsItsPlace("copies", in: model)
    }

    @ViewBuilder
    private func summary(_ sets: [CopyGroup]) -> some View {
        VStack(alignment: .leading, spacing: Kit.Space.medium) {
            HStack(alignment: .firstTextBaseline, spacing: Kit.Space.medium) {
                // The empty states' look, whether or not there's anything: one line that says what's here.
                Text(sentence(sets))
                    .font(Kit.Font.note)
                    .foregroundStyle(Kit.Text.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                @Bindable var model = model
                HelpButton(
                    isShown: $model.copiesHelpShown, help: UIText.Inspector.Copies.helpButton, rows: UIText.Inspector.Copies.helpRows,
                    footer: UIText.Inspector.Copies.helpFooter)
            }
            if model.copiesReading {
                ThinBar(fraction: Double(model.copiesGroupsDone) / Double(max(model.copiesGroupsTotal, 1)), tint: Kit.Text.secondary, height: 4)
                Text(UIText.Inspector.Copies.comparing(formatBytes(model.copiesBytesRead)))
                    .font(Kit.Font.detail.monospacedDigit())
                    .foregroundStyle(Kit.Text.tertiary)
            }
        }
    }

    private func sentence(_ sets: [CopyGroup]) -> String {
        if model.tree?.isPartial != false { return UIText.Shared.waitingForScan }
        guard model.copies != nil else { return UIText.Inspector.Copies.lookingForDuplicates }
        let back = sets.reduce(UInt64(0)) { $0 &+ $1.back }
        if back == 0 { return model.copiesReading ? UIText.Inspector.Copies.lookingForDuplicates : UIText.Inspector.Copies.noDuplicates }
        return UIText.Inspector.Copies.inDuplicates(formatBytes(back))
    }
}

/// One of the sets folded away. It asks for itself whether the pointer on the ring lights it, so the others aren't made
/// again when it does.
private struct FoldedRow: View {
    let model: AppModel
    let group: CopyGroup
    /// Shorter ways to write its title, worked out among the list's.
    let titles: [String]
    let subtitle: String
    let value: String
    let open: () -> Void

    var body: some View {
        ListRow(
            title: group.title, titles: titles, detail: subtitle.isEmpty ? nil : subtitle, trailing: value, isLit: model.litCopyGroup.isLit(group.id),
            markWidth: ListDot.size,
            onHover: { inside in
                if inside { model.pointAtCopyGroup(group) } else { model.stopPointing(atCopyGroup: group) }
            }, onTap: open,
            mark: { ListDot(colour: group.colour.swiftUI) })
    }
}

/// What's folded away under the duplicates, as "Done another way" is in Free Up: hardlinks, clones and symlinks, which take no
/// extra space.
private struct Folded: View {
    let model: AppModel
    /// What it's remembered as while it's open. Not its title, which may be reworded.
    let id: String
    let title: String
    let groups: [CopyGroup]
    let total: UInt64?

    var body: some View {
        let isOpen = Binding(
            get: { model.copiesOpen.contains(id) },
            set: { now in
                if now { model.copiesOpen.insert(id) } else { model.copiesOpen.remove(id) }
            })
        Fold(title: title, count: groups.count.formatted(), trailing: total.map(formatBytes), isOpen: isOpen) {
            let shown = Array(groups.prefix(80))
            let forms = ListNames.forms(shown.map(\.title))
            LazyVStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, group in
                    FoldedRow(model: model, group: group, titles: forms[index], subtitle: subtitle(group), value: value(group)) { open(group) }
                }
            }
            .padding(.leading, Kit.Space.regular)
        }
    }

    private func subtitle(_ g: CopyGroup) -> String {
        guard let tree = model.tree else { return "" }
        // Said apart, so two places that end the same way don't read as one.
        let places = CopiesMap.places(Array(g.others.prefix(2)), in: tree, short: true)
        let more = max(g.others.count - 2, 0)
        switch g.kind {
        case .sameFile: return UIText.Inspector.Copies.hardlinked(places, more: more)
        case .sharedCopy: return UIText.Inspector.Copies.cloned(places, more: more)
        case .alias, .broken:
            // Where the symlink is, and what it points to: a path, which says when it's missing or on a disk that isn't connected.
            let target = g.kind == .alias && g.home != 0 ? CopiesMap.place(g.home, in: tree) : (g.target ?? "")
            return UIText.Inspector.Copies.points(CopiesMap.place(g.others[0], in: tree, short: true), to: target)
        case .duplicate: return ""
        }
    }

    private func value(_ g: CopyGroup) -> String {
        g.kind == .sameFile || g.kind == .sharedCopy ? formatBytes(g.size) : ""
    }

    private func open(_ g: CopyGroup) {
        model.openFromList(g.home != 0 && g.kind != .broken ? g.home : g.others[0])
    }
}
