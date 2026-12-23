import SwiftUI

/// What changed in the folder you're in, at the top of the inspector's list in Changes: what the ring lights, by name,
/// biggest first. With an earlier scan to compare with, what shrank has a list of its own.
struct ChangesList: View {
    let model: AppModel

    var body: some View {
        // Until everything has been read, there's nothing to say yet; the list under it says why.
        if model.hasFullAccess, model.tree?.isPartial == false {
            VStack(alignment: .leading, spacing: Kit.Space.large) {
                section(heading, model.changesListed(shrinking: false), of: model.changeRows, id: "grew")
                if !model.changeShrank.isEmpty {
                    section(UIText.Inspector.Changes.shrank, model.changesListed(shrinking: true), of: model.changeShrank, id: "shrank")
                }
            }
            .padding(.bottom, Kit.Space.large)
        }
    }

    private var heading: String {
        model.changeWindow.isUntouched
            ? UIText.Inspector.untouched : model.changeUsesHistory ? UIText.Inspector.Changes.grew : UIText.Inspector.Changes.newOrChanged
    }

    private func section(_ title: String, _ rows: [ChangeRow], of all: [ChangeRow], id: String) -> some View {
        PanelSection(title: title) {
            if all.isEmpty {
                EmptyNote(title: nothing)
            } else {
                let biggest = Double(max(abs(all[0].delta), 1))
                let titles = ListNames.forms(rows.map(\.title), inFolders: rows.map(\.subtitle))
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        line(row, titles: titles[index], biggest: biggest)
                    }
                    if all.count > rows.count {
                        Button(UIText.Inspector.more(all.count - rows.count)) {
                            Motion.animate(.snappy(duration: 0.2)) { _ = model.changesListedInFull.insert(id) }
                        }
                        .buttonStyle(.textLink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Kit.rowInset)
                        .padding(.top, 3)
                    }
                }
            }
        }
    }

    private func line(_ row: ChangeRow, titles: [String], biggest: Double) -> some View {
        let size = formatBytes(row.delta.magnitude), colour = self.colour(of: row)
        let isFolder = model.tree.map { $0.nodes[Int(row.node)].has(NodeFlag.directory) } ?? false
        return ListRow(
            title: row.title, titles: titles, detail: row.subtitle, details: ListNames.folderForms(row.subtitle),
            trailing: model.changeWindow.isUntouched
                ? size : row.delta < 0 ? UIText.Middle.freeSpaceDown(size) : UIText.RingNames.grew(size),
            isLit: model.listCursor.isLit(ListStop.id(ofChange: row)), markWidth: ListDot.size,
            share: (Double(row.delta.magnitude) / biggest, colour),
            onHover: { inside in
                if inside { model.light(pointingAt: row.node) } else { model.letGo(of: [row.node]) }
            },
            onTap: { model.openFromList(row.node) }
        ) {
            ListDot(colour: colour, isOpen: isFolder)
        }
        .named(NamedThing(row.node), in: model)
        .id(ListStop.id(ofChange: row))
    }

    /// The colour its piece has on the ring.
    private func colour(of row: ChangeRow) -> Color {
        let bytes = model.tree.map { $0.totals[Int(row.node)] } ?? 0
        return model.changeWindow.isUntouched
            ? Lenses.untouchedLab(untouched: row.delta.magnitude, bytes: bytes).swiftUI
            : Lenses.changeLab(delta: row.delta, bytes: bytes).swiftUI
    }

    private var nothing: String {
        if model.changeWindow.isUntouched { return UIText.Inspector.Changes.nothingUntouched }
        return model.changeWindow == .lastScan && !model.changeUsesHistory
            ? UIText.Inspector.Changes.noScanToCompare : UIText.Inspector.Changes.nothingChanged
    }
}
