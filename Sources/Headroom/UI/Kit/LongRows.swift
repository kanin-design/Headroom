import SwiftUI

/// A long list in a scrolling panel, whose rows are all one height. It takes the room every row would, but starts with only
/// the rows in sight and a few around them: Backup's two lists of eighty, made whole, held up every switch to Backup. The
/// others are made a few at a time once the panel is at rest, so by the time you scroll it's a list like any other:
/// making rows during a scroll drops frames.
///
/// Not a `LazyVStack`. That one guesses the height of the rows it hasn't made, and moves the scroll position as the panel
/// goes away, so a switch to Free Up and back lost your place. Here the list is always its full height, so nothing around
/// it moves, whichever rows are made.
struct LongRows<Item, ID: Hashable, Row: View>: View {
    let items: [Item]
    let id: KeyPath<Item, ID>
    let spacing: CGFloat
    /// Always one view, whatever the item: a row's place is worked out from its number.
    let row: (Item) -> Row
    private let note: (Range<Int>) -> Void
    /// A new one each time the panel makes the list again, and the same one as the rows in sight change.
    private let version = ListVersion()
    @State private var inSight: Range<Int>
    /// How many rows beyond those in sight have been made since, on either side.
    @State private var beyond = 0

    /// `inSight` are the rows made before the list has been laid out: those in sight when it was last on screen, which `note`
    /// is told, or a window's worth from the top.
    init(
        _ items: [Item], id: KeyPath<Item, ID>, spacing: CGFloat = Kit.Space.small, inSight: Range<Int>? = nil,
        note: @escaping (Range<Int>) -> Void = { _ in }, @ViewBuilder row: @escaping (Item) -> Row
    ) {
        self.items = items
        self.id = id
        self.spacing = spacing
        self.row = row
        self.note = note
        _inSight = State(initialValue: inSight ?? 0..<LongList.atFirst)
    }

    /// `name` is what the rows in sight are remembered under in the model while the panel is off screen.
    init(_ items: [Item], id: KeyPath<Item, ID>, name: String, in model: AppModel, @ViewBuilder row: @escaping (Item) -> Row) {
        self.init(items, id: id, inSight: model.rowsInSight[name], note: { model.rowsInSight[name] = $0 }, row: row)
    }

    var body: some View {
        let made = LongList.made(inSight, beyond: beyond, of: items.count)
        RowsOfOneHeight(count: items.count, first: made.lowerBound, spacing: spacing) {
            ForEach(items[made], id: id) { item in
                KeptRow(version: version, id: item[keyPath: id], item: item, row: row).equatable()
            }
        }
        .onGeometryChange(for: Range<Int>.self) { [count = items.count, spacing] list in
            // Not in a scroll view: all of it is in sight.
            guard let sight = list.bounds(of: .scrollView) else { return 0..<count }
            return LongList.inSight(from: sight.minY, to: sight.maxY, height: list.size.height, count: count, spacing: spacing)
        } action: { rows in
            note(rows)
            if beyond < items.count { still { inSight = rows } }
        }
        .task(id: items.count) {
            // Once the switch that brought the panel has been seen, and with a moment for everything else in between.
            try? await Task.sleep(for: .milliseconds(700))
            while beyond < items.count, !Task.isCancelled {
                still { beyond += LongList.step / 2 }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    /// Makes rows on its own, not as part of what else is moving.
    private func still(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }
}

private final class ListVersion: Sendable {}

/// A row that stays as it is while the list only makes others. SwiftUI can't tell whether what makes a row has changed, so
/// it made every row again each time a few more came into sight, a dropped frame or two each time.
private struct KeptRow<Item, ID: Hashable, Row: View>: View, Equatable {
    let version: ListVersion
    let id: ID
    let item: Item
    let row: (Item) -> Row

    var body: some View { row(item) }

    nonisolated static func == (one: Self, other: Self) -> Bool { one.version === other.version && one.id == other.id }
}

/// Which rows of a long list are made.
enum LongList {
    /// Rows are made and let go this many at a time, so scrolling changes the list once in a while and not for every row.
    static let step = 8
    /// The rows made before the list has been laid out and can tell which are in sight: a window's worth.
    static let atFirst = 24

    /// The rows between two heights in the list, and up to a step more on either side.
    static func inSight(from top: CGFloat, to bottom: CGFloat, height: CGFloat, count: Int, spacing: CGFloat) -> Range<Int> {
        let pitch = (height + spacing) / CGFloat(max(count, 1))
        guard count > 0, pitch > 0, top.isFinite, bottom.isFinite else { return 0..<0 }
        let rows = CGFloat(count)
        let first = Int(min(max((top / pitch).rounded(.down), 0), rows))
        let last = Int(min(max((bottom / pitch).rounded(.up), 0), rows))
        guard first < last else { return first..<first }
        return max(first / step * step - step, 0)..<min((last + step - 1) / step * step + step, count)
    }

    /// The rows to make: those in sight and as many as `beyond` on either side. With none in sight, the nearest few, which
    /// say how high a row is.
    static func made(_ inSight: Range<Int>, beyond: Int = 0, of count: Int) -> Range<Int> {
        let first = min(inSight.lowerBound, max(count - step, 0)), last = max(inSight.upperBound, first + step)
        return max(first - beyond, 0)..<min(last + beyond, count)
    }
}

/// Rows of one height, some of a longer list: each in its own place in it, in the room the whole list takes.
private struct RowsOfOneHeight: Layout {
    let count: Int
    /// The number in the list of the first row given.
    let first: Int
    let spacing: CGFloat

    /// How high a row is, measured once. The panel asks for the list's size several times each time it's laid out, and rows
    /// that come into sight later are no other height.
    typealias Cache = CGFloat?

    func makeCache(subviews: Subviews) -> Cache { nil }
    func updateCache(_ cache: inout Cache, subviews: Subviews) {}

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let row = rowHeight(proposal.width, subviews, &cache)
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return CGSize(width: width, height: max(CGFloat(count) * (row + spacing) - spacing, 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let row = rowHeight(bounds.width, subviews, &cache)
        for (at, view) in subviews.enumerated() {
            let y = bounds.minY + CGFloat(first + at) * (row + spacing)
            view.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    /// The list's own edges, as for any plain box. Left to itself, SwiftUI places every row again to ask each for its own.
    func explicitAlignment(
        of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) -> CGFloat? { nil }

    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) -> CGFloat? { nil }

    /// The lowest of the first few rows: a name in a script with taller letters doesn't set the height of every row.
    private func rowHeight(_ width: CGFloat?, _ subviews: Subviews, _ cache: inout Cache) -> CGFloat {
        if let known = cache { return known }
        cache = subviews.prefix(LongList.step).map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }.min()
        return cache ?? 0
    }
}
