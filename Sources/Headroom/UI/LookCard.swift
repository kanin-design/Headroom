import AppKit
import SwiftUI

/// The card Shift-Space opens: what something is, what it's like, and what you can do about it. It fills its own window, which
/// `LookPanel` keeps.
struct LookCard: View {
    let model: AppModel
    let look: Look
    let isFolder: Bool

    /// What the window's shape is made from: the height of the card's own parts, and a film's or a picture's shape.
    private struct Shaping: Equatable {
        var chrome: CGFloat
        var aspect: CGFloat?
    }

    private static let space = "LookCard"

    var body: some View {
        // A map whose numbers change is a new map, so reading it is enough to follow them.
        if let tree = model.tree {
            let aspect = model.lookDetails.node == look.node ? model.lookDetails.aspect : nil
            VStack(alignment: .leading, spacing: 0) {
                header(tree)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(FrameReader { model.lookContentFrame = $0 })
                    // The card's own parts are what's left of it around this, read once they're laid out, together with the
                    // shape of what's shown. So the window takes a film's or a picture's shape once, from both, never first
                    // from the header the last thing had.
                    .onGeometryChange(for: Shaping.self) { proxy in
                        let card = proxy.bounds(of: .named(Self.space))?.height ?? proxy.size.height
                        return Shaping(chrome: (card - proxy.size.height).rounded(), aspect: aspect)
                    } action: { shaping in
                        model.lookChrome = shaping.chrome
                        LookPanel.shared.fit()
                    }
                footer(tree)
            }
            .coordinateSpace(.named(Self.space))
        }
    }

    private func header(_ tree: DiskTree) -> some View {
        let node = look.node
        let thing = NamedThing(node)
        let name = node == 0 ? model.realName(of: 0) : model.displayName(node)
        let path = node == 0 || HiddenNames.isOn ? nil : tree.path(node).map(DiskTree.friendly)
        let bytes = tree.totals[Int(node)]
        return HStack(alignment: .top, spacing: Kit.rowInset) {
            if !look.back.isEmpty {
                Button {
                    model.lookBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(Kit.Font.strong)
                }
                .buttonStyle(.symbol(circle: 26))
                .help(UIText.Shared.back)
            }
            if !HiddenNames.isOn, let real = model.realPath(of: node) {
                Image(nsImage: FileIcons.icon(for: real))
                    .resizable()
                    .frame(width: 40, height: 40)
            }
            VStack(alignment: .leading, spacing: 3) {
                PanelTitle(title: name, subtitle: path, copyTitle: { model.copyName(of: thing) }, copySubtitle: { model.copyPath(of: thing) })
                let details = model.lookDetails.node == node ? model.lookDetails : LookDetails()
                if let facts = [model.facts(of: node), details.media].compactMap({ $0 }).joined(separator: UIText.Shared.factsSeparator).nilIfEmpty {
                    Self.line(facts)
                }
                if let decide = [details.lastUse, details.frees.map { freesText($0) }].compactMap({ $0 }).joined(
                    separator: UIText.Shared.factsSeparator
                ).nilIfEmpty {
                    Self.line(decide)
                }
                if node != 0, let links = Accounting.hoverLine(node, bytes: bytes, in: tree) {
                    Text(links)
                        .font(Kit.Font.label)
                        .foregroundStyle(Kit.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Kit.Space.small)
            VStack(alignment: .trailing, spacing: Kit.Space.regular) {
                Button {
                    model.closeLook()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.symbol(circle: 22))
                .help(UIText.Card.close)
                Text(tree.sizeText(node))
                    .font(Kit.Font.figure)
                    .foregroundStyle(Kit.Text.primary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, Kit.Space.section)
        .padding(.bottom, Kit.rowInset)
        .named(thing, in: model)
        // Anywhere on it but a button moves the window.
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
    }

    /// A line of what's known about it, under its name.
    private static func line(_ text: String) -> some View {
        Text(text)
            .font(Kit.Font.detail)
            .foregroundStyle(Kit.Text.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var content: some View {
        if isFolder {
            LookFolder(model: model, node: look.node)
        } else if !HiddenNames.isOn, let path = model.realPath(of: look.node) {
            let url = URL(fileURLWithPath: path)
            Group {
                if LookMedia.isFilm(url) { LookFilm(model: model, url: url) } else { LookPreview(url: url) }
            }
            .background(.black.opacity(0.55))
        }
    }

    private func footer(_ tree: DiskTree) -> some View {
        let node = look.node
        let goesIn = model.lookGoesIn(node, in: tree)
        // Every button named when the card is wide enough. In a narrow one the folder for the Finder loses its name first,
        // then the other, never to a cut-off name.
        return ViewThatFits(in: .horizontal) {
            footerRow(node, goesIn: goesIn, named: 2)
            footerRow(node, goesIn: goesIn, named: 1)
            footerRow(node, goesIn: goesIn, named: 0)
        }
        .controlSize(.regular)
        .padding(.horizontal, Kit.Space.section)
        .padding(.vertical, Kit.Space.large)
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
    }

    @ViewBuilder
    private func footerLabel(_ title: String, _ symbol: String, named: Bool) -> some View {
        if named {
            Label(title, systemImage: symbol)
        } else {
            Label(title, systemImage: symbol).labelStyle(.iconOnly).help(title)
        }
    }

    private func footerRow(_ node: UInt32, goesIn: Bool, named: Int) -> some View {
        HStack(spacing: Kit.Space.regular) {
            Button {
                model.openLooked()
            } label: {
                footerLabel(
                    goesIn ? UIText.Card.goInto : UIText.Shared.open, goesIn ? "arrow.right.circle" : "arrow.up.forward.app",
                    named: named > 0)
            }
            .buttonStyle(.glass)
            if node != 0 {
                Button {
                    model.reveal(node)
                } label: {
                    footerLabel(UIText.Shared.showInFinder, "folder", named: named > 1)
                }
                .buttonStyle(.glass)
            }
            Spacer(minLength: Kit.Space.small)
            // The tick is the mode's: in Backup it selects a file to move, in Free Up something to clean.
            if model.mode == .backup {
                if model.backupTakes(node) { BackupTick(model: model, node: node) }
            } else if model.canPlan(node) {
                FreeUpTick(model: model, node: node)
            }
            if node != 0 {
                DeleteMenu(model: model, node: node)
            }
        }
    }
}

/// Ticks it for Free Up from the card, in the colour of the box it's suggested in, or as something picked by hand.
private struct FreeUpTick: View {
    let model: AppModel
    let node: UInt32

    var body: some View {
        let planned = model.isPlanned(node)
        Button {
            model.toggleSelection(of: NamedThing(node))
        } label: {
            HStack(spacing: 7) {
                TickMark(planned, color: model.planColour(of: node), size: 15)
                Text(UIText.Shared.freeUp)
            }
        }
        .buttonStyle(.glass)
        .help(planned ? UIText.Card.deselectInFreeUp : UIText.Card.selectInFreeUp)
    }
}

/// Ticks a file for Backup from the card, in Backup's blue, on whichever half it's on.
private struct BackupTick: View {
    let model: AppModel
    let node: UInt32

    var body: some View {
        let selected = model.isSelectedForBackup(node)
        Button {
            model.toggleBackup(node)
        } label: {
            HStack(spacing: 7) {
                TickMark(selected, color: Kit.blue, size: 15)
                Text(UIText.Shared.backup)
            }
        }
        .buttonStyle(.glass)
        .help(selected ? UIText.Card.deselectForBackup : UIText.Card.selectForBackup)
    }
}

extension AppModel {
    /// Whether the card offers Backup's tick for this: a file, on either half, that isn't a moved file's ghost.
    fileprivate func backupTakes(_ node: UInt32) -> Bool {
        guard let tree, Int(node) < tree.count, !tree.isGhost(node) else { return false }
        let n = tree.nodes[Int(node)]
        return node != 0 && !n.has(NodeFlag.directory) && !n.has(NodeFlag.synthetic)
    }

    /// Whether a file on the map is on Backup's list, or picked on the drive's half.
    fileprivate func isSelectedForBackup(_ node: UInt32) -> Bool {
        guard let tree, Int(node) < tree.count, let raw = tree.path(node) else { return false }
        if let pair, pair.tree === tree, tree.isInside(node, pair.driveSide) {
            guard let file = pair.driveFile(node) else { return false }
            return driveSelection.contains { $0.path == file.path }
        }
        return backup.has(PathMath.visible(raw))
    }
}

extension String {
    fileprivate var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Where something ended up in the window.
private struct FrameReader: View {
    let report: (CGRect) -> Void

    var body: some View {
        GeometryReader { geometry in
            Color.clear.onChange(of: geometry.frame(in: .global), initial: true) { _, frame in report(frame) }
        }
    }
}
