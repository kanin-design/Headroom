import AppKit
import QuickLookThumbnailing
import SwiftUI

/// What's inside, biggest first, in the ring's colours. The size is already known, so it's there at once.
struct LookFolder: View {
    let model: AppModel
    let node: UInt32
    @State private var pointing = LookPointing()

    private let pictureHeight: CGFloat = 78

    var body: some View {
        if let tree = model.tree {
            let rows = model.lookRows(of: node, in: tree)
            // The biggest, in the order the ring has them.
            let top = node == 0 ? Array(rows.prefix(300)) : tree.ordered(Array(rows.prefix(300)), by: model.sortBy)
            let biggest = Double(max(rows.first.map { tree.totals[Int($0)] } ?? 1, 1))
            let own = node == 0 ? 0 : tree.nodes[Int(node)].bytes
            let pictures = model.lookMedia(of: node)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: Kit.Space.regular) {
                        if !pictures.isEmpty {
                            LookPictures(model: model, files: pictures, height: pictureHeight, pointing: pointing)
                        }
                        // Names cut as the ring cuts them, among this folder's (DESIGN.md, Names).
                        let forms = ListNames.forms(top.map { model.displayName($0) }, around: [tree.name(node)])
                        LazyVStack(spacing: 0) {
                            ForEach(Array(top.enumerated()), id: \.element) { index, row in
                                let colour = model.listColor(row, in: tree)
                                ListRow(
                                    title: model.displayName(row), titles: forms[index], trailing: tree.sizeText(row),
                                    isLit: model.lookCursor == index,
                                    markWidth: ListDot.size, share: (Double(tree.totals[Int(row)]) / biggest, colour),
                                    onHover: { inside in pointing.hover(row, inside: inside, in: model) },
                                    onTap: { model.showInLook(row) }
                                ) {
                                    ListDot(colour: colour, isOpen: tree.nodes[Int(row)].has(NodeFlag.directory))
                                }
                                .named(NamedThing(row), in: model)
                                .id(row)
                            }
                            if own > 0 {
                                ListRow(
                                    title: UIText.Card.smallerItems, trailing: formatBytes(own), markWidth: ListDot.size,
                                    share: (Double(own) / biggest, Kit.Text.quaternary)
                                ) {
                                    ListDot(colour: Kit.Text.quaternary)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, Kit.Space.regular)
                    .padding(.vertical, Kit.Space.medium)
                }
                .scrollIndicators(.never)
                .frame(maxHeight: .infinity, alignment: .top)
                .onChange(of: model.lookCursor) { _, cursor in
                    if let cursor, top.indices.contains(cursor) {
                        Motion.animate(.easeOut(duration: 0.14)) { proxy.scrollTo(top[cursor]) }
                    }
                }
            }
        }
    }
}

/// The biggest photos and videos inside, so a folder can be recognised without reading a name.
private struct LookPictures: View {
    let model: AppModel
    let files: [UInt32]
    let height: CGFloat
    let pointing: LookPointing
    @State private var pictures: [UInt32: NSImage] = [:]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Kit.Space.medium), count: 3), spacing: Kit.Space.medium) {
            ForEach(files, id: \.self) { file in
                LookPictureCell(picture: pictures[file], height: height)
                    .onHover { inside in pointing.hover(file, inside: inside, in: model) }
                    .onTapGesture { model.showInLook(file) }
                    .named(NamedThing(file), in: model)
                    .help(model.realName(of: file))
            }
        }
        .task(id: files) {
            pictures = [:]
            let paths = files.compactMap { file in model.realPath(of: file).map { (file, $0) } }
            // All at once, and each shows as soon as it's ready.
            await withTaskGroup(of: (UInt32, NSImage?).self) { group in
                for (file, path) in paths {
                    group.addTask {
                        let request = QLThumbnailGenerator.Request(
                            fileAt: URL(fileURLWithPath: path), size: CGSize(width: 240, height: 160), scale: 2, representationTypes: .thumbnail)
                        return (file, try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage)
                    }
                }
                for await (file, picture) in group where !Task.isCancelled {
                    if let picture { Motion.animate(.easeOut(duration: 0.16)) { pictures[file] = picture } }
                }
            }
        }
    }
}

/// One picture in the card's grid. The cell is sized first and the picture is laid over it, filling it and cut at its edges.
/// Laid out with the cell, a wide picture made the cell as wide as itself, over the cells beside it, and so was the place
/// that lights it.
struct LookPictureCell: View {
    let picture: NSImage?
    let height: CGFloat

    var body: some View {
        Rectangle()
            .fill(Kit.Fill.card)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay {
                if let picture {
                    Image(nsImage: picture)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Kit.Radius.row, style: .continuous))
            .contentShape(Rectangle())
    }
}

/// Which of the card's rows or pictures lit the ring last. Moving straight from one to the next, the next can say the
/// pointer is in before the last says it's out, so leaving one puts the light out only while it's still the one lit.
@MainActor
final class LookPointing {
    private(set) var lit: UInt32?

    /// What the ring is told.
    enum Light: Equatable {
        case on(UInt32)
        case off
    }

    /// The pointer came onto `node`, or left it.
    func hover(_ node: UInt32, inside: Bool, in model: AppModel) {
        switch hover(node, inside: inside) {
        case .on(let lit): model.highlight(node: lit)
        case .off: model.highlight(node: nil)
        case nil: break
        }
    }

    /// What the ring is told when the pointer comes onto `node` or leaves it: nothing, when it leaves one that's no longer lit.
    func hover(_ node: UInt32, inside: Bool) -> Light? {
        if inside {
            lit = node
            return .on(node)
        }
        guard lit == node else { return nil }
        lit = nil
        return .off
    }
}
