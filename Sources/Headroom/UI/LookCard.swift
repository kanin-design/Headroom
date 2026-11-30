import AVKit
import AppKit
import QuickLookThumbnailing
import QuickLookUI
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
        // Every button named when the card is wide enough; otherwise the first two keep only their icons, never a cut-off name.
        return ViewThatFits(in: .horizontal) {
            footerRow(node, goesIn: goesIn, named: true)
            footerRow(node, goesIn: goesIn, named: false)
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

    private func footerRow(_ node: UInt32, goesIn: Bool, named: Bool) -> some View {
        HStack(spacing: Kit.Space.regular) {
            Button {
                model.openLooked()
            } label: {
                footerLabel(
                    goesIn ? UIText.Card.goInto : UIText.Shared.open, goesIn ? "arrow.right.circle" : "arrow.up.forward.app",
                    named: named)
            }
            .buttonStyle(.glass)
            if node != 0 {
                Button {
                    model.reveal(node)
                } label: {
                    footerLabel(UIText.Shared.showInFinder, "folder", named: named)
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

/// What's inside, biggest first, in the ring's colours. The size is already known, so it's there at once.
private struct LookFolder: View {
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

/// A film, played where it is with macOS's own controls. A click on the picture plays it or pauses it, and the bar along
/// the bottom, which shows when the pointer is over the film, is the controls'.
private struct LookFilm: View {
    let model: AppModel
    let url: URL
    @State private var film: FilmPlayer?

    var body: some View {
        ZStack {
            FilmView(player: film?.player) { film?.toggle() }
            if film?.isPlaying != true {
                // A symbol drawn as big as the play button it is, not words.
                Image(systemName: "play.fill")
                    .font(Kit.Font.playMark)
                    .foregroundStyle(Kit.Text.primary)
                    .frame(width: 64, height: 64)
                    .glassEffect(.regular, in: Circle())
                    .allowsHitTesting(false)
                    .transition(Motion.arrival(from: .bottom).combined(with: .scale(scale: 0.9)))
            }
        }
        .task(id: url) {
            film?.stop()
            film = FilmPlayer(url: url, model: model)
        }
        .onDisappear {
            film?.stop()
            film = nil
        }
    }
}

/// A film's player, and whether it's playing, for as long as the card shows the film. Whatever starts or stops it, the
/// picture or the controls, the card hears of it.
@MainActor @Observable
private final class FilmPlayer {
    let player: AVPlayer
    private(set) var isPlaying = false
    @ObservationIgnored private var watch: NSKeyValueObservation?
    @ObservationIgnored private weak var model: AppModel?

    init(url: URL, model: AppModel) {
        player = AVPlayer(url: url)
        self.model = model
        model.lookIsPlaying = false
        watch = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let playing = player.timeControlStatus != .paused
            Task { @MainActor in self?.playing(playing) }
        }
    }

    private func playing(_ now: Bool) {
        guard now != isPlaying else { return }
        Motion.animate(.easeOut(duration: 0.15)) { isPlaying = now }
        model?.lookIsPlaying = now
    }

    func toggle() {
        if player.timeControlStatus == .paused {
            // From the start again once it has reached the end.
            if let item = player.currentItem, item.currentTime() >= item.duration { player.seek(to: .zero) }
            player.play()
        } else {
            player.pause()
        }
    }

    func stop() {
        player.pause()
        watch = nil
        model?.lookIsPlaying = false
    }
}

private struct FilmView: NSViewRepresentable {
    let player: AVPlayer?
    /// A click on the picture.
    let click: () -> Void

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.videoGravity = .resizeAspect
        view.player = player
        // A click on the picture is taken between the picture and the controls, where AVKit leaves room for an app's own
        // views: wherever the controls are, and however tall, a click on them stays theirs.
        if let overlay = view.contentOverlayView {
            let clicks = FilmClickLayer(frame: overlay.bounds)
            clicks.autoresizingMask = [.width, .height]
            clicks.click = click
            overlay.addSubview(clicks)
        }
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
        for case let clicks as FilmClickLayer in view.contentOverlayView?.subviews ?? [] { clicks.click = click }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}

/// Plays a film or pauses it at a click on its picture. A double-click opens the film in its app, which the card's own
/// watch of the mouse sees to (`AppModel.watchLookEvents`), so only the first click of one is this layer's. It's the first
/// click in a window that never takes the keyboard, so it counts, and dragging on the picture doesn't move the window.
private final class FilmClickLayer: NSView {
    var click: () -> Void = {}

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        if event.clickCount == 1, bounds.contains(convert(event.locationInWindow, from: nil)) { click() }
    }
}

/// macOS's own preview: a PDF scrolls, a song plays, and whatever else it can read looks as it does in the Finder.
private struct LookPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        // Optional only because its Objective-C init returns `id`: it makes a view for any frame.
        // swift-format-ignore: NeverForceUnwrap
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.autostarts = false
        view.shouldCloseWithWindow = false
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if view.previewItem?.previewItemURL != url { view.previewItem = url as NSURL }
    }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
        view.close()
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
