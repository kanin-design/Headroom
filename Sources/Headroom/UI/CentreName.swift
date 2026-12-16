import SwiftUI

/// The name in the middle of the ring, in every state that has one: what's pointed at, the folder you're in, the folder both
/// disks are of. The first way of writing it that fits is used (DESIGN.md, *The name, when it doesn't fit*): the whole name
/// on one line; on two smaller lines, if it's 48 characters or fewer; each shorter form on one line, then on two; last, the
/// shortest cut once more in the middle. Each is measured as it's laid out, across and down, so a form that would need a
/// third line is passed over rather than cut. Nothing is ever made smaller than its size.
struct CentreName: View {
    /// The name, then shorter ways of writing it, longest first.
    let forms: [String]
    let u: CGFloat
    let opacity: Double
    /// A "‹" before it: a click in the middle goes back out of the folder it names.
    var goesBack = false

    var body: some View {
        let g = CentreGrid(u: u)
        let forms = self.forms.isEmpty ? [""] : self.forms
        let one = Font.system(size: g.title, weight: .semibold), two = Font.system(size: g.twoLineTitle, weight: .semibold)
        ViewThatFits(in: [.horizontal, .vertical]) {
            ForEach(Array(forms.enumerated()), id: \.offset) { at, form in
                written(Text(form).font(one).fixedSize(), g)
                if at > 0 || form.count <= 48 {
                    written(Text(form).font(two).lineLimit(nil).frame(width: g.twoLineWidth), g)
                }
            }
            written(Text(forms[forms.count - 1]).font(one).lineLimit(1).truncationMode(.middle), g)
        }
        // Measured against less than three lines, not the room itself: two lines fill the room, and as laid out they can
        // come to a fraction of a point more. Drawn at the room's foot either way.
        .frame(width: g.width, height: g.nameFits, alignment: .bottom)
        .foregroundStyle(.white.opacity(opacity))
    }

    @ViewBuilder
    private func written(_ name: some View, _ g: CentreGrid) -> some View {
        if goesBack {
            HStack(spacing: 2) {
                Image(systemName: "chevron.left")
                    .font(.system(size: g.caption, weight: .bold))
                    .foregroundStyle(.white.opacity(0.42))
                name
            }
        } else {
            name
        }
    }
}

/// The names in the middle that aren't a piece's, and so have no forms from the ring: the folder you're in, and in Backup
/// the folder both disks are of. Each is cut as the ring cuts names (`ShortNames`), among the biggest of its neighbours in
/// the folder it's in, leaving out what the folders around it already say. Worked out once for each of the last few.
@MainActor
enum CentreNames {
    private struct Key: Equatable {
        let tree: ObjectIdentifier
        let node: UInt32
    }

    private static var known: [(key: Key, forms: [String])] = []

    /// The node's name, then shorter ways of writing it, longest first. `name` names a node of `tree`.
    static func forms(of node: UInt32, in tree: DiskTree, name: (UInt32) -> String) -> [String] {
        let full = name(node)
        guard node != 0, Int(node) < tree.count else { return [full] }
        let key = Key(tree: ObjectIdentifier(tree), node: node)
        if let hit = known.first(where: { $0.key == key }), hit.forms.first == full { return hit.forms }
        let parent = tree.nodes[Int(node)].parent
        // As many neighbours as the ring names among, the biggest.
        var neighbours = tree.children(parent).filter { $0 != node }
        if neighbours.count > 259 { neighbours = Array(neighbours.sorted { tree.totals[Int($0)] > tree.totals[Int($1)] }.prefix(259)) }
        let around = tree.ancestors(of: parent).map(name)
        let forms = ShortNames.forms(of: [full] + neighbours.map(name), around: around).first ?? [full]
        known.removeAll { $0.key == key }
        known.append((key, forms))
        if known.count > 8 { known.removeFirst() }
        return forms
    }
}

/// Where everything in the middle of the ring goes, worked out from its size `u`: the side of the square it's drawn in,
/// 0.86 of the hole across, about 222 points in a 1440 × 900 window with the inspector closed. Every state uses the same
/// places, so nothing moves with the pointer or with what's written.
///
/// Text comes in three sizes a step of ×1.2 apart: the name, what's said about the number, and a quieter third line. The
/// number is more than three times the name, so there are two clear levels: the number, and what's said about it.
///
/// Down the middle, as offsets from the ring's middle: an icon, always in the same place; the name's room, two lines
/// high, with the name at its foot, so a name of one line sits as close above the number as the line under it hangs
/// below (0.035 u, about 7 points, between the digits and each); the number, its digits centred on the ring's middle;
/// and room for two lines under it. A second line of a name grows up toward the icon, which stays where it is.
/// Everything is inside the hole with room to spare: where the icon is, the hole is still 0.95 u across.
struct CentreGrid {
    let u: CGFloat

    // Sizes.
    var title: CGFloat { u * 0.072 }
    /// The line under the number while something is pointed at (when it was last used, its other paths, what changed): as
    /// large as the name, as decided on 2026-11-06.
    var status: CGFloat { title }
    var detail: CGFloat { u * 0.060 }
    var caption: CGFloat { u * 0.050 }
    /// A name on two lines, a step smaller so both fit the room.
    var twoLineTitle: CGFloat { u * 0.062 }
    var icon: CGFloat { detail }

    // Widths.
    var width: CGFloat { u * 0.86 }
    var twoLineWidth: CGFloat { u * 0.78 }
    /// The lines under the number: where they are, the hole is at least 1.05 u across.
    var lineWidth: CGFloat { u * 0.95 }

    // Places, as offsets of each part's middle from the ring's middle, down positive.
    // The digits' capitals reach 0.082 u either side of the middle; 0.035 u clear of them sit the name's foot above and the
    // first line's capitals below.
    var iconY: CGFloat { -u * 0.31 }
    /// The name's room runs from 0.249 u above the middle down to 0.100 u above it, where a line's foot sits 0.035 u clear of
    /// the digits.
    var titleY: CGFloat { -u * 0.1745 }
    var titleHeight: CGFloat { u * 0.149 }
    /// How high a name may be and count as fitting: more than two lines at `twoLineTitle` (about 0.148 u), less than three
    /// (about 0.22 u).
    var nameFits: CGFloat { u * 0.18 }
    var numberHeight: CGFloat { u * 0.28 }
    /// Where the lines under the number start, so the first one's capitals are 0.035 u under the digits, and how much room
    /// they have.
    var belowTop: CGFloat { u * 0.103 }
    var belowHeight: CGFloat { u * 0.2 }
    var lineGap: CGFloat { detail * 0.25 }
}
