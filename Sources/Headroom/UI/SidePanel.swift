import SwiftUI

/// The inspector beside the map: the mode's panel, or what a search found. In Changes, the time to compare with sits on
/// top; in Copies with Free Up, the duplicates take the place of the suggestions.
struct SidePanel: View {
    let model: AppModel

    /// How wide it opens. Wide enough for Free Up's evidence, ticks and plan, and you can drag it wider.
    static let idealWidth: CGFloat = 384

    var body: some View {
        Group {
            if model.isSearching {
                SearchPanel(model: model)
            } else {
                VStack(spacing: 0) {
                    if model.view == .changes { ChangesWindow(model: model) }
                    Group {
                        if model.mode == .backup {
                            BackupPanel(model: model)
                        } else if model.view == .copies {
                            CopiesPanel(model: model)
                        } else {
                            FreeUpPanel(model: model)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    NextStepBar(model: model)
                }
            }
        }
        // Never taller than the window. Measured as if it had no width at all, a line that wraps rather than being cut
        // short counts as hundreds of points tall, and without this the inspector grew to fit it: the list's top went under
        // the toolbar and the bar below it off the bottom of the window.
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: Shared pieces

extension AppModel {
    /// Whether the fold of this name in a panel is open, kept here so it stays open while the panel is off screen.
    func fold(_ name: String) -> Binding<Bool> {
        Binding(
            get: { self.openFolds.contains(name) },
            set: { open in
                if open { self.openFolds.insert(name) } else { self.openFolds.remove(name) }
            })
    }

    /// What a search lights on the ring while no row of it is pointed at: the first of what it found.
    var searchLit: [UInt32] { Array(searchResults.prefix(400)) }
}

extension View {
    /// Keeps a panel's list where it was scrolled to while the panel is off screen: switching mode, view or a search and
    /// back finds it as it was.
    func keepsItsPlace(_ panel: String, in model: AppModel) -> some View {
        modifier(KeepsItsPlace(model: model, panel: panel))
    }
}

private struct KeepsItsPlace: ViewModifier {
    let model: AppModel
    let panel: String
    @State private var position: ScrollPosition

    init(model: AppModel, panel: String) {
        self.model = model
        self.panel = panel
        _position = State(initialValue: ScrollPosition(y: model.panelScroll[panel] ?? 0))
    }

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self) {
                $0.contentOffset.y + $0.contentInsets.top
            } action: { _, y in
                model.panelScroll[panel] = y
            }
    }
}

extension KeptLine {
    /// The most kept things a fold lists before saying how many more.
    static let most = 80

    /// The line under a fold of kept things cut short, under their names.
    static func more(_ count: Int) -> some View {
        MoreLine(text: UIText.Inspector.more(count))
            .padding(.leading, Kit.rowInset + Kit.markSlot)
    }
}

struct PanelTitle: View {
    let title: String
    var subtitle: String? = nil
    var copyTitle: (() -> Void)? = nil
    var copySubtitle: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Kit.Font.title)
                .foregroundStyle(Kit.Text.primary)
                .lineLimit(2)
                .truncationMode(.middle)
                .clickToCopy(copyTitle, help: UIText.Shared.clickToCopyName)
            if let subtitle {
                Text(subtitle)
                    .font(Kit.Font.detail)
                    .foregroundStyle(Kit.Text.tertiary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .clickToCopy(copySubtitle, help: UIText.Inspector.clickToCopyPath)
            }
        }
    }
}

// MARK: Map

struct DeleteMenu: View {
    let model: AppModel
    let node: UInt32

    var body: some View {
        let planned = model.isPlanned(node)
        Menu {
            ThingMenuItems(actions: model.deleteActions(for: NamedThing(node)))
        } label: {
            Label(
                planned ? UIText.Inspector.deleteSelected : UIText.Shared.delete, systemImage: planned ? "checkmark.circle.fill" : "trash")
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .fixedSize()
    }
}

// MARK: Changes

private struct ChangesWindow: View {
    let model: AppModel

    private var windows: [ChangeWindow] { [.lastScan, .days(1), .days(7), .days(30)] }

    private var untouched: Bool { model.changeWindow.isUntouched }

    var body: some View {
        VStack(alignment: .leading, spacing: Kit.Space.medium) {
            picker(windows, name: UIText.Inspector.Changes.changedIn)
            HStack(spacing: Kit.Space.regular) {
                PickerLabel(text: UIText.Inspector.untouched)
                    .padding(.leading, Kit.rowInset)
                picker(ChangeWindow.untouchedWindows, name: UIText.Inspector.untouchedFor)
            }
            scale
                .padding(.leading, Kit.rowInset)
                .padding(.top, Kit.Space.tight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Kit.panelInset)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    /// Both rows choose the one window: each lights only when it's one of its own.
    private func picker(_ windows: [ChangeWindow], name: String) -> some View {
        Segmented(name: name, options: windows, selection: model.changeWindow, title: \.title) { model.setChangeWindow($0) }
    }

    /// The ring's colours as a scale, taken from the ring itself: how much of each piece is new or changed, or untouched. None
    /// of it stays quiet, as on the ring, and the first sliver fades in from there; the bar gives that its own short stretch
    /// at the start, because on the ring it all happens in the first percent.
    private var scale: some View {
        let colour: (Double) -> Color =
            untouched
            ? { Lenses.untouchedLab(untouched: UInt64($0 * 1e9), bytes: 1_000_000_000).swiftUI }
            : { Lenses.changeLab(delta: Int64($0 * 1e9), bytes: 1_000_000_000).swiftUI }
        let fade = 0.08
        let stops = (0...24).map { i -> Gradient.Stop in
            let at = Double(i) / 24
            let share = at < fade ? at / fade * 0.01 : 0.01 + (at - fade) / (1 - fade) * 0.99
            return Gradient.Stop(color: colour(share), location: at)
        }
        return HStack(spacing: 6) {
            Text(UIText.Inspector.Changes.scaleLow)
            LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
                .frame(width: 112, height: 6)
                .clipShape(Capsule())
                // The ring's colours give off light, and so does their scale.
                .shadow(color: colour(0.8).opacity(0.4), radius: 3)
            Text(UIText.Inspector.Changes.scaleHigh)
        }
        .font(Kit.Font.caption.weight(.medium).monospacedDigit())
        .foregroundStyle(Kit.Text.tertiary)
    }
}

// MARK: Search

private struct SearchPanel: View {
    let model: AppModel
    @State private var helpShown = false

    /// How many, where, and how much they take: in the folder the search keeps to, or on the map when small files are
    /// listed under it too.
    private static func title(_ model: AppModel) -> String {
        let count = model.searchResults.count.formatted(), size = formatBytes(model.searchBytes)
        if let folder = model.searchFolderName { return UIText.Inspector.Search.inFolder(count, folder, size) }
        return model.searchesSmallFiles ? UIText.Inspector.Search.onTheMap(count, size) : UIText.Inspector.Search.found(count, size)
    }

    var body: some View {
        if let tree = model.tree {
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: Kit.rowInset) {
                        // Like the list on the Map, it says when there's more than it shows.
                        HStack(alignment: .firstTextBaseline, spacing: Kit.Space.medium) {
                            PanelTitle(
                                title: Self.title(model),
                                subtitle: model.searchResults.count > Search.listed ? UIText.Inspector.Search.top120Shown : nil
                            )
                            Spacer(minLength: 0)
                            HelpButton(
                                isShown: $helpShown, help: UIText.Inspector.Search.helpButton, rows: UIText.Inspector.Search.helpRows,
                                footer: UIText.Inspector.Search.helpFooter)
                        }
                        .padding(.horizontal, Kit.rowInset)
                        MapFinds(model: model, tree: tree)
                        if model.searchesSmallFiles {
                            SmallFilesFound(model: model, tree: tree)
                                .padding(.top, Kit.Space.large)
                        }
                    }
                    .padding(Kit.panelInset)
                }
                .coordinateSpace(.named(FindsList.space))
                .background(FindsList(model: model))
                .scrollEdgeEffectStyle(.soft, for: .all)
                .scrollIndicators(.never)
                // The lit row stays in sight as the keys move it.
                .onChange(of: model.searchCursor) { _, row in
                    switch row {
                    case .map(let node): scroller.scrollTo(node)
                    case .small(let file): scroller.scrollTo(file)
                    case nil: break
                    }
                }
            }
        }
    }
}

/// What a search found on the map: the first in the order chosen (`AppModel.searchListed`).
private struct MapFinds: View {
    let model: AppModel
    let tree: DiskTree

    var body: some View {
        let listed = model.searchListed
        let biggest = Double(max(model.searchResults.first.map { tree.totals[Int($0)] } ?? 1, 1))
        // Names cut as the ring cuts them, among the rows in the same folder (DESIGN.md, Names).
        let parents = listed.map { tree.nodes[Int($0)].parent }
        let cut = ListNames.forms(listed.map { tree.name($0) }, inFolders: parents.map { tree.path($0) ?? "" })
        let byDate = model.sortBy == .date
        LazyVStack(spacing: 0) {
            ForEach(Array(listed.enumerated()), id: \.element) { index, node in
                let row = SearchRow.map(node)
                let n = tree.nodes[Int(node)]
                let colour = Palette.color(tree.dominantKind(node)).swiftUI
                // The folder only where it changes: a row in the same folder as the one above leaves it out.
                let folder = index > 0 && parents[index - 1] == n.parent ? nil : FindLine.folder(tree.path(n.parent))
                let line = FindLine(date: byDate ? FindLine.date(tree.newest[Int(node)]) : nil, folder: folder)
                ListRow(
                    title: tree.name(node), titles: cut[index], detail: line.text, details: line.forms,
                    trailing: formatBytes(tree.totals[Int(node)]), isLit: model.searchCursor == row, markWidth: ListDot.size,
                    share: (Double(tree.totals[Int(node)]) / biggest, colour),
                    onHover: { inside in
                        if inside { model.pointerOnFind = row } else if model.pointerOnFind == row { model.pointerOnFind = nil }
                        // A row that only scrolled under a still pointer as the keys moved doesn't take the ring over. Off the
                        // row, what was found lights again, unless the next row has lit already.
                        guard !model.pointerIsStill else { return }
                        if inside { model.light(pointingAt: node) } else { model.letGo(of: [node], lighting: model.searchLit) }
                    },
                    onTap: { model.clickFind(row) }
                ) {
                    ListDot(colour: colour, isOpen: n.has(NodeFlag.directory))
                }
                .named(NamedThing(node), in: model)
                .onContinuousHover { phase in
                    if case .active = phase { model.pointerMoved(onFind: row) }
                }
                .modifier(DragsOut(model: model, row: row))
                .background {
                    if model.searchCursor == row { LitFind(model: model, row: row) }
                }
            }
        }
    }
}

/// The list of what was found, as AppKit has it: its place on the screen, and the space its rows are placed in, so the
/// card can sit beside the lit row.
private struct FindsList: NSViewRepresentable {
    static let space = "FindsList"
    let model: AppModel

    func makeNSView(context: Context) -> NSView {
        let view = Place()
        model.findsView = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        model.findsView = view
    }

    /// Laid out top down, as SwiftUI places the rows, and never in the way of the pointer.
    private final class Place: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Where the lit row is in the list, told to the model each time it lights or the list scrolls.
private struct LitFind: View {
    let model: AppModel
    let row: SearchRow

    var body: some View {
        Color.clear.onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(FindsList.space))
        } action: { frame in
            model.litFindMoved(row, to: frame)
        }
    }
}

/// The line under a find: its date when sorted by date, then its folder when it isn't the one above's.
@MainActor
private struct FindLine {
    let date: String?
    let folder: String?

    var text: String? {
        switch (date, folder) {
        case (let date?, let folder?): UIText.Inspector.Search.dated(date, folder)
        case (let date?, nil): date
        case (nil, let folder?): folder
        case (nil, nil): nil
        }
    }

    /// Shorter ways to write it, the folder cut as every list cuts it, the date kept whole.
    var forms: [String] {
        guard let folder else { return text.map { [$0] } ?? [] }
        let folders = ListNames.folderForms(folder)
        return date.map { date in folders.map { UIText.Inspector.Search.dated(date, $0) } } ?? folders
    }

    /// A folder as a path you'd say, nil for none.
    static func folder(_ path: String?) -> String? { path.map(DiskTree.friendly).flatMap { $0.isEmpty ? nil : $0 } }

    /// A date as the Finder's lists write it, shorter: today and yesterday with the time, this year by day and month,
    /// before that with the year. Nil for none.
    static func date(_ seconds: UInt32) -> String? {
        guard seconds > 0 else { return nil }
        let date = Date(timeIntervalSince1970: TimeInterval(seconds))
        let calendar = Calendar.current
        if calendar.isDateInToday(date) || calendar.isDateInYesterday(date) { return relative.string(from: date) }
        return (calendar.isDate(date, equalTo: Date(), toGranularity: .year) ? thisYear : otherYears).string(from: date)
    }

    private static let relative: DateFormatter = {
        let f = DateFormatter()
        f.locale = Titles.locale
        f.doesRelativeDateFormatting = true
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()
    private static let thisYear: DateFormatter = {
        let f = DateFormatter()
        f.locale = Titles.locale
        f.setLocalizedDateFormatFromTemplate("d MMM")
        return f
    }()
    private static let otherYears: DateFormatter = {
        let f = DateFormatter()
        f.locale = Titles.locale
        f.setLocalizedDateFormatFromTemplate("d MMM yyyy")
        return f
    }()
}

/// A row of what was found can be dragged onto the Finder, a player or Mail. Onto a Finder folder it moves on the same
/// disk and copies to another, as from the Finder, unless Headroom wouldn't put it in the Trash: then it's only copied.
/// It can't be dropped on the Trash, where Move to Trash and its Undo don't see it.
private struct DragsOut: ViewModifier {
    let model: AppModel
    let row: SearchRow

    func body(content: Content) -> some View {
        if let url = model.url(of: row) {
            content
                .draggable(url)
                .dragConfiguration(
                    DragConfiguration(
                        operationsOutsideApp: .init(allowCopy: true, allowMove: model.mayMoveFind(row), allowDelete: false)
                    )
                )
                .onDragSessionUpdated { session in
                    if case .ended(let operation) = session.phase, operation == .move { model.findDraggedAway() }
                }
        } else {
            content
        }
    }
}

/// What the search found among the small files, apart from what's on the map. They aren't on it, so each row lights and
/// goes to its folder.
private struct SmallFilesFound: View {
    let model: AppModel
    let tree: DiskTree

    var body: some View {
        let found = model.smallFound
        // None found says so under the heading, so it has no count.
        let trailing = model.smallFilesGap == nil ? found.flatMap { $0.count == 0 ? nil : Self.counted($0) } : nil
        PanelSection(title: UIText.Inspector.Search.smallFiles, trailing: trailing, help: UIText.Inspector.Search.smallFilesHelp) {
            switch model.smallFilesGap {
            case .onDrive:
                EmptyNote(title: UIText.Inspector.Search.onlyOnTheMac, detail: UIText.Inspector.Search.smallFilesNotSearched)
            case .notRead:
                EmptyNote(
                    title: model.isScanning ? UIText.Shared.waitingForScan : UIText.Inspector.Search.notReadYet,
                    detail: model.isScanning ? nil : UIText.Inspector.Search.scanAgainReadsThem)
            case nil:
                if let found { rows(found) }
            }
        }
    }

    @ViewBuilder
    private func rows(_ found: SmallFileResults) -> some View {
        if found.count == 0 { EmptyNote(title: UIText.Inspector.Search.noneFound) }
        // The biggest, in the order chosen.
        let files = model.listedSmallFiles
        let biggest = Double(max(found.top.first?.bytes ?? 1, 1))
        let forms = ListNames.forms(files.map(\.name), inFolders: files.map(\.folderPath))
        let byDate = model.sortBy == .date
        LazyVStack(spacing: 0) {
            ForEach(Array(files.enumerated()), id: \.element) { index, file in
                let row = SearchRow.small(file)
                let colour = Palette.color(file.kind).swiftUI
                let folder = index > 0 && files[index - 1].folderPath == file.folderPath ? nil : FindLine.folder(file.folderPath)
                let line = FindLine(date: byDate ? FindLine.date(file.modified) : nil, folder: folder)
                ListRow(
                    title: file.name, titles: forms[index], detail: line.text, details: line.forms, trailing: formatBytes(file.bytes),
                    isLit: model.searchCursor == row, markWidth: ListDot.size, share: (Double(file.bytes) / biggest, colour),
                    onHover: { inside in
                        if inside { model.pointerOnFind = row } else if model.pointerOnFind == row { model.pointerOnFind = nil }
                        guard !model.pointerIsStill else { return }
                        // Files in one folder light the same piece, so each row is known by its file.
                        if inside {
                            model.light(pointingAt: file.onScreen, for: file)
                        } else {
                            model.letGo(of: file, lighting: model.searchLit)
                        }
                    },
                    onTap: { model.clickFind(row) }
                ) {
                    ListDot(colour: colour)
                }
                .contextMenu {
                    Button(UIText.Shared.open) { model.open(file) }
                    Button(UIText.Shared.showInFinder) { model.reveal(file) }
                    Button(UIText.Shared.copyPath) { model.copyPath(of: file) }
                }
                .onContinuousHover { phase in
                    if case .active = phase { model.pointerMoved(onFind: row) }
                }
                .modifier(DragsOut(model: model, row: row))
            }
        }
    }

    private static func counted(_ found: SmallFileResults) -> String {
        found.count > SmallFiles.shown
            ? UIText.Inspector.Search.smallFilesFound(found.count.formatted(), top: SmallFiles.shown)
            : UIText.Inspector.Search.smallFilesFound(found.count.formatted())
    }
}
