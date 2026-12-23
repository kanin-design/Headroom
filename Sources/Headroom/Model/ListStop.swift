/// A row the keyboard's cursor can stop at in the inspector's list.
enum ListStop: Identifiable {
    case box(Box)
    /// A thing in an opened box, or one with a box of its own.
    case thing(WinRow, in: Box)
    case copies(CopyGroup)
    /// One of Backup's large files.
    case file(UInt32)
    /// Something that grew or shrank, or went untouched, in Changes.
    case change(ChangeRow)

    var id: String {
        switch self {
        case .box(let box): box.id
        case .thing(let row, let box): Self.id(of: row, in: box)
        case .copies(let set): set.id
        case .file(let node): Self.id(ofFile: node)
        case .change(let row): Self.id(ofChange: row)
        }
    }

    /// By its box too: the same thing can be in an agent's box and in a suggestion's.
    static func id(of row: WinRow, in box: Box) -> String { box.isOneThing ? box.id : box.id + "/" + row.id }
    static func id(ofFile node: UInt32) -> String { "file:\(node)" }
    /// By which way it went too: a folder can hold what grew and what shrank.
    static func id(ofChange row: ChangeRow) -> String { "change:\(row.delta < 0 ? "-" : "+")\(row.node)" }

    /// The one suggestion it stands for: a box with several is opened to get at one of them.
    var row: WinRow? {
        switch self {
        case .thing(let row, _): row
        case .box(let box): box.rows.count == 1 ? box.rows[0] : nil
        case .copies, .file, .change: nil
        }
    }

    /// Free Up's rows from the top as the list shows them: each box, and in an open one, the things listed.
    static func all(in boxes: [Box], open: Set<String>, listedInFull: Set<String>) -> [ListStop] {
        boxes.flatMap { box -> [ListStop] in
            if box.isOneThing, let row = box.rows.first { return [.thing(row, in: box)] }
            guard open.contains(box.id) else { return [.box(box)] }
            let inside =
                box.kids.isEmpty
                ? box.listed(inFull: listedInFull.contains(box.id)).map { .thing($0, in: box) }
                : all(in: box.kids, open: open, listedInFull: listedInFull)
            return [.box(box)] + inside
        }
    }
}
