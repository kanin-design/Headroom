import AppKit
import Foundation
import Testing
@testable import SunburstKit

/// Names set along the arc of their piece.
@Suite("Names along arcs")
@MainActor
struct ArcTextTests {
    private let font = LabelFont.title.font
    private let mb: UInt64 = 1_000_000

    @Test("A line is its glyphs in reading order, each around its own middle")
    func glyphs() {
        let line = GlyphLine.make("Media 12", font: font)
        #expect(line.glyphs.count == 8)
        #expect(line.width > 30 && line.width < 80)
        #expect(zip(line.glyphs, line.glyphs.dropFirst()).allSatisfy { $0.middle < $1.middle })
        #expect(line.glyphs[5].outline == nil || line.glyphs[5].outline!.isEmpty, "a space draws nothing")
        let m = try! #require(line.glyphs[0].outline).boundingBoxOfPath
        #expect(abs(m.midX) < 1.5, "an outline sits around its own middle")
        #expect(GlyphLine.make("Media 12", font: font).width == line.width)
    }

    @Test("The same letter standing the same way is one outline in every line it's in, and still its own shape")
    func sharedOutlines() throws {
        let one = GlyphLine.make("oxo", font: font), other = GlyphLine.make("xo", font: font)
        let last = try #require(one.glyphs[2].outline)
        #expect(other.glyphs[1].outline === last, "the o that ends each line is the same outline")
        #expect(GlyphLine.make("o", font: font).glyphs[0].outline === last)
        let x = try #require(one.glyphs[1].outline)
        #expect(x !== last && x.boundingBoxOfPath != last.boundingBoxOfPath, "an x is another outline")
        #expect(abs(last.boundingBoxOfPath.midX) < 1.5, "and each still sits around its own middle")
        let bigger = GlyphLine.make("o", font: NSFont.systemFont(ofSize: font.pointSize * 2, weight: .semibold))
        #expect(try #require(bigger.glyphs[0].outline).boundingBoxOfPath.width > last.boundingBoxOfPath.width * 1.5, "a font has its own")
    }

    @Test("At the top it reads clockwise with its top outwards, on the circle it's given")
    func top() {
        let line = GlyphLine.make("Hxx", font: font)
        let path = ArcText.path(line, center: CGPoint(x: 200, y: 200), radius: 100, angle: 0, turned: false)
        let box = path.boundingBoxOfPath
        #expect(abs(box.midX - 200) < 1.5, "its middle is at the angle")
        #expect(abs(box.maxY - 100) < 1.2, "the baseline is on the circle")
        #expect(box.minY < 93 && box.minY > 88, "and capitals stand outwards from it")
        let first = ArcText.path(GlyphLine.make("H", font: font), center: CGPoint(x: 200, y: 200), radius: 100,
                                 angle: -line.width / 2 / 100, turned: false).boundingBoxOfPath
        #expect(first.midX < 200, "the first letter is on the left")
    }

    @Test("It reads clockwise across the top and down both sides; only the bottom third is turned, never upside down")
    func bottom() {
        #expect(!ArcText.isTurned(at: 0.3) && !ArcText.isTurned(at: 2 * .pi - 0.3))
        // Down the sides, past 3 and 9 o'clock, names still read clockwise, as their neighbours above them do.
        #expect(!ArcText.isTurned(at: .pi / 2 + 0.3) && !ArcText.isTurned(at: 3 * .pi / 2 - 0.3))
        #expect(!ArcText.isTurned(at: .pi * 0.66) && !ArcText.isTurned(at: .pi * 1.34))
        #expect(ArcText.isTurned(at: .pi) && ArcText.isTurned(at: .pi * 0.75) && ArcText.isTurned(at: .pi * 1.25))
        #expect(ArcText.isTurned(at: -.pi) && !ArcText.isTurned(at: 2 * .pi + 0.3), "any turn of the circle")
        let line = GlyphLine.make("Hxx", font: font)
        let center = CGPoint(x: 200, y: 200)
        let box = ArcText.path(line, center: center, radius: 100, angle: .pi, turned: true).boundingBoxOfPath
        #expect(abs(box.midX - 200) < 1.5)
        #expect(abs(box.maxY - 300) < 1.2, "the baseline is on the circle, at the bottom")
        #expect(box.minY > 288 && box.minY < 293, "and capitals stand inwards, which is up there")
        // The capital is the first letter: it's the tallest, so the left third of the line reaches highest.
        var leftTop = CGFloat.infinity, rightTop = CGFloat.infinity
        ArcText.path(line, center: center, radius: 100, angle: .pi, turned: true).applyWithBlock { element in
            let p = element.pointee.points[0]
            if p.x < box.minX + box.width / 3 { leftTop = min(leftTop, p.y) }
            if p.x > box.maxX - box.width / 3 { rightTop = min(rightTop, p.y) }
        }
        #expect(leftTop < rightTop - 1, "the capital H is on the left")
    }

    @Test("Stacked, the name is above its size: outside it where it reads clockwise, inside it where it's turned")
    func stacked() {
        func setting(at angle: CGFloat) -> ArcSetting {
            ArcSetting(title: "Films", value: "12 GB", arc: .init(center: .zero, radius: 200, angle: angle, lines: .stacked))
        }
        let up = setting(at: 0.4), down = setting(at: .pi + 0.4)
        #expect(up.lines.count == 2 && !up.turned && down.turned)
        #expect(up.lines[0].radius > up.lines[1].radius + 10)
        #expect(down.lines[0].radius < down.lines[1].radius - 10)
        #expect(!up.lines[0].isValue && up.lines[1].isValue)
    }

    @Test("On one line, the name comes first the way it reads")
    func inLine() {
        func setting(at angle: CGFloat) -> ArcSetting {
            ArcSetting(title: "Films", value: "12 GB", arc: .init(center: .zero, radius: 200, angle: angle, lines: .inLine))
        }
        let up = setting(at: 0.4), down = setting(at: .pi + 0.4)
        #expect(up.lines[0].angle < 0.4 && up.lines[1].angle > 0.4, "clockwise: the name at the smaller angle")
        #expect(down.lines[0].angle > .pi + 0.4 && down.lines[1].angle < .pi + 0.4, "turned: at the larger")
        #expect(abs(up.lines[0].radius - up.lines[1].radius) < 0.01)
        let alone = ArcSetting(title: "Films", value: "12 GB", arc: .init(center: .zero, radius: 200, angle: 0.4, lines: .titleOnly))
        #expect(alone.lines.count == 1 && abs(alone.lines[0].angle - 0.4) < 0.0001)
    }

    @Test("A name fits along an arc that's long enough, in as many lines as the band holds")
    func fitting() throws {
        // Films is a long piece of the second ring, too thin for a name set straight.
        let tree = TestTree([("Media/Films/a.mov", 350 * mb), ("Media/Films/b.mov", 250 * mb), ("Media/c.mov", 300 * mb), ("other", 100 * mb)])
        let layout = RingLayout.build(tree: tree, focus: 0, parts: tree.parts, colorer: { _ in .zero })
        let films = try #require(layout.piece(of: tree.node("Media/Films")).map { layout.pieces[$0] })
        #expect(films.ring == 1 && films.sweep > 3)
        func area(_ radius: CGFloat) -> LabelArea {
            LabelArea(center: CGPoint(x: 500, y: 400), radius: radius, width: 1000, height: 800, bottom: 776)
        }
        let band = CGFloat(films.r1 - films.r0)
        // A ring big enough that the band holds two lines, then one, then none.
        let two = try #require(LabelPlacer.along(title: "Films", value: "900 MB", piece: films, area: area(34 / band)))
        #expect(two.lines == .stacked)
        #expect(abs(two.radius - CGFloat(films.r0 + films.r1) / 2 * 34 / band) < 0.01 && two.center == CGPoint(x: 500, y: 400))
        #expect(abs(two.angle - CGFloat(films.midAngle)) < 0.0001)
        let one = try #require(LabelPlacer.along(title: "Films", value: "900 MB", piece: films, area: area(24 / band)))
        #expect(one.lines == .inLine)
        #expect(LabelPlacer.along(title: "Films", value: "900 MB", piece: films, area: area(14 / band)) == nil, "too thin for any")
        // A name too long for the arc with its size keeps the name; longer still, nothing.
        let long = String(repeating: "W", count: Int(CGFloat(films.sweep) * CGFloat(films.r0 + films.r1) / 2 * 24 / band / 13))
        #expect(LabelPlacer.along(title: long, value: "900 MB", piece: films, area: area(24 / band))?.lines == .titleOnly)
        #expect(LabelPlacer.along(title: long + long, value: "900 MB", piece: films, area: area(24 / band)) == nil)
        #expect(LabelPlacer.along(title: "Films", value: "", piece: films, area: area(34 / band))?.lines == .titleOnly, "nothing to say under it")
    }

    @Test("A long thin piece is named along its arc, and then not at the side as well")
    func placed() throws {
        let tree = TestTree([("Media/Films/a.mov", 350 * mb), ("Media/Films/b.mov", 250 * mb), ("Media/c.mov", 300 * mb), ("other", 100 * mb)])
        let layout = RingLayout.build(tree: tree, focus: 0, parts: tree.parts, colorer: { _ in .zero })
        let area = LabelArea(center: CGPoint(x: 500, y: 400), radius: 300, width: 1000, height: 800, bottom: 776)
        var named = LabelPlacer.Placed()
        let labels = LabelPlacer.inside(layout: layout, order: LabelPlacer.order(layout), area: area, named: &named) { p in
            // Too wide to sit straight in a band that curves away under it.
            p.isSmaller ? nil : (p.node == tree.node("Media/Films") ? "Films from the last ten years" : tree.nodes[Int(p.node)].name, "1 GB")
        }
        let films = try #require(labels.first { $0.node == tree.node("Media/Films") })
        #expect(films.place == .along && films.arc != nil && !films.isAtSide)
        let at = try #require(layout.piece(of: tree.node("Media/Films")))
        #expect(named.labelled.contains(at))
        let picks = LabelPlacer.bigPieces(layout: layout, order: LabelPlacer.order(layout), named: &named) { _ in ("x", "y") }
        #expect(!picks.contains { $0.index == at })
        // Its middle is on its own piece.
        let dx = films.position.x - 500, dy = films.position.y - 400
        var angle = atan2(dx, -dy)
        if angle < 0 { angle += 2 * .pi }
        #expect(layout.hit(angle: Float(angle), radius: Float(hypot(dx, dy) / 300)) == at)
        #expect(labels.contains { $0.place == .inside }, "and what fits set straight still is")
        #expect(labels.filter { layout.pieces[$0.pieceIndex].ring == 0 }.allSatisfy { $0.place == .inside },
                "the first ring is always set straight")
    }

    @Test("From the second ring out, a name that doesn't fit along its piece isn't set straight there")
    func neverStraightPastTheFirstRing() throws {
        // A thin wedge at three o'clock in the second ring: too short an arc for its name, thick enough for it set straight.
        let tree = TestTree([("A/a1.mov", 232 * mb), ("A/a2 long.mov", 35 * mb), ("b.mov", 250 * mb), ("c.mov", 250 * mb), ("d.mov", 233 * mb)])
        let layout = RingLayout.build(tree: tree, focus: 0, parts: tree.parts, colorer: { _ in .zero })
        let a2 = try #require(layout.piece(of: tree.node("A/a2 long.mov")))
        #expect(layout.pieces[a2].ring == 1)
        let area = LabelArea(center: CGPoint(x: 500, y: 400), radius: 300, width: 1000, height: 800, bottom: 776)
        var named = LabelPlacer.Placed()
        let labels = LabelPlacer.inside(layout: layout, order: LabelPlacer.order(layout), area: area, named: &named) { p in
            p.isSmaller ? nil : (tree.nodes[Int(p.node)].name, "32 MB")
        }
        #expect(!labels.contains { $0.pieceIndex == a2 }, "not along its arc, so not on it at all")
        #expect(labels.filter { layout.pieces[$0.pieceIndex].ring > 0 }.allSatisfy { $0.place == .along })
        #expect(!named.labelled.contains(a2), "left for the side")
    }

    @Test("Past a band, the first ring of things is the one set straight")
    func pastABand() throws {
        // The band holds the two folders; what's in them is the first ring of things.
        var tree = TestTree([("Media/Films/a.mov", 350 * mb), ("Media/Films/b.mov", 250 * mb), ("Media/c.mov", 300 * mb),
                             ("Other/d.mov", 100 * mb)])
        tree.hasBand = true
        let layout = RingLayout.build(tree: tree, focus: 0, parts: tree.parts, colorer: { _ in .zero })
        #expect(layout.levels.first?.isThin == true)
        let area = LabelArea(center: CGPoint(x: 500, y: 400), radius: 300, width: 1000, height: 800, bottom: 776)
        var named = LabelPlacer.Placed()
        let labels = LabelPlacer.inside(layout: layout, order: LabelPlacer.order(layout), area: area, named: &named) { p in
            p.isSmaller ? nil : (tree.nodes[Int(p.node)].name, "1 GB")
        }
        #expect(!labels.contains { layout.pieces[$0.pieceIndex].ring == 0 }, "nothing is named on the band")
        let first = labels.filter { layout.pieces[$0.pieceIndex].ring == 1 }
        #expect(first.count >= 2 && first.allSatisfy { $0.place == .inside })
        let a = try #require(labels.first { $0.node == tree.node("Media/Films/a.mov") })
        #expect(layout.pieces[a.pieceIndex].ring == 2 && a.place == .along)
    }
}

/// Names out at the sides, when the things they name are crowded together.
@Suite("Names at the sides")
@MainActor
struct SideNameTests {
    private let mb: UInt64 = 1_000_000

    /// Half the ring is one folder whose six small things end at six o'clock, on the right; the other half is one file.
    private func crowded() -> (RingLayout, TestTree, [LabelPlacer.Pick]) {
        var files: [(String, UInt64)] = [("A/big.mov", 300 * mb), ("B.mov", 500 * mb)]
        for i in 1...6 { files.append(("A/small\(i).mov", UInt64(40 - i) * mb)) }
        let tree = TestTree(files)
        let layout = RingLayout.build(tree: tree, focus: 0, parts: tree.parts, colorer: { _ in .zero })
        let picks = (1...6).map { i -> LabelPlacer.Pick in
            let at = layout.piece(of: tree.node("A/small\(i).mov"))!
            return LabelPlacer.Pick(index: at, title: "small\(i)", value: "1 MB", score: Double(40 - i))
        }
        return (layout, tree, picks)
    }

    private let area = LabelArea(center: CGPoint(x: 500, y: 400), radius: 250, width: 1000, height: 800, bottom: 776)

    @Test("Things crowded near six o'clock on one side are named on both")
    func shared() {
        let (layout, _, picks) = crowded()
        #expect(picks.allSatisfy { layout.pieces[$0.index].midAngle < .pi }, "all on the right, to begin with")
        let labels = LabelPlacer.sides(picks, layout: layout, area: area, eachCounts: true)
        let right = labels.filter { $0.place == .right }, left = labels.filter { $0.place == .left }
        #expect(!left.isEmpty && !right.isEmpty)
        #expect(abs(left.count - right.count) <= 1)
        // What crossed over is what's nearest six o'clock.
        let crossed = left.map { layout.pieces[$0.pieceIndex].midAngle }, stayed = right.map { layout.pieces[$0.pieceIndex].midAngle }
        #expect(crossed.min()! > stayed.max()!)
    }

    @Test("No name is far from its piece, and no line crosses another")
    func near() {
        let (layout, _, picks) = crowded()
        let labels = LabelPlacer.sides(picks, layout: layout, area: area, eachCounts: true)
        for side in [SunburstLabel.Place.left, .right] {
            let names = labels.filter { $0.place == side }.sorted { $0.position.y < $1.position.y }
            for (a, b) in zip(names, names.dropFirst()) {
                #expect(b.position.y - a.position.y >= 34.9, "a name has its own room")
                // Down the right side angles grow; down the left, past six o'clock, they shrink.
                let first = layout.pieces[a.pieceIndex].midAngle, second = layout.pieces[b.pieceIndex].midAngle
                #expect(side == .right ? first < second : first > second)
            }
            for name in names {
                let mid = CGFloat(layout.pieces[name.pieceIndex].midAngle)
                let level = min(max(400 - cos(mid) * (250 + 26), 24), 776)
                #expect(abs(name.position.y - level) <= 35 * 2.5 + 0.01)
            }
        }
    }

    @Test("A name at the side is the longest form that fits its column at full size, and the view gets the same room")
    func longestThatFits() throws {
        // A season's episodes, named at the left of a ring with 204 points beside it.
        var files: [(String, UInt64)] = [("B.mov", 500 * mb)]
        for e in 1...4 { files.append(("Show/Northwater Mysteries (2021) - S01E0\(e) - 1080p WEB-DL.mkv", UInt64(60 - e) * mb)) }
        let tree = TestTree(files)
        let layout = RingLayout.build(tree: tree, focus: 0, parts: tree.parts, colorer: { _ in .zero })
        let order = LabelPlacer.order(layout)
        let short = ShortNames(layout: layout, pieces: order, context: [""]) { tree.nodes[Int(layout.pieces[$0].node)].name }
        let picks = (1...4).compactMap { e -> LabelPlacer.Pick? in
            let name = "Northwater Mysteries (2021) - S01E0\(e) - 1080p WEB-DL.mkv"
            return layout.piece(of: tree.node("Show/" + name)).map { LabelPlacer.Pick(index: $0, title: name, value: "1 MB", score: Double(10 - e)) }
        }
        let labels = LabelPlacer.sides(picks, layout: layout, area: area, eachCounts: true, short: short)
        #expect(labels.count == 4 && labels.allSatisfy { $0.place == .left })
        func width(_ text: String) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: LabelFont.sideTitle.font]).width) }
        for label in labels {
            let column: CGFloat = 500 - 250 - 34
            #expect(label.room == column - 12, "from the column to the view's edge")
            let forms = short.forms(of: label.pieceIndex, full: picks.first { $0.index == label.pieceIndex }?.title ?? "")
            let at = try #require(forms.firstIndex(of: label.title))
            #expect(forms.count > 1 && at > 0, "the whole name doesn't fit")
            #expect(width(label.title) <= label.room, "at 12 points, never smaller")
            #expect(width(forms[at - 1]) > label.room, "the longest that fits")
        }
        // A name with no shorter form is written whole, for the view to cut once in the middle.
        let long = String(repeating: "Lantern ", count: 8) + "end.mkv"
        let one = LabelPlacer.sides([LabelPlacer.Pick(index: picks[0].index, title: long, value: "1 MB", score: 1)], layout: layout, area: area,
                                    eachCounts: true)
        #expect(one.first?.title == long)
    }

    @Test("As many names at a side as rows fit between the top and the bottom, and never more than seven")
    func rowsThatFit() {
        // Six small things just before twelve o'clock, on the left: each level with a row between 100 and 170 points down.
        var files: [(String, UInt64)] = [("B.mov", 900 * mb)]
        for i in 1...6 { files.append(("s\(i).mov", UInt64(16 - i) * mb)) }
        let tree = TestTree(files)
        let layout = RingLayout.build(tree: tree, focus: 0, parts: tree.parts, colorer: { _ in .zero })
        let picks = (1...6).compactMap { i -> LabelPlacer.Pick? in
            layout.piece(of: tree.node("s\(i).mov")).map { LabelPlacer.Pick(index: $0, title: "s\(i)", value: "1 MB", score: Double(16 - i)) }
        }
        #expect(picks.count == 6 && picks.allSatisfy { layout.pieces[$0.index].midAngle > 5.5 })
        // Three rows, 35 points apart, fit from 100 down to 170.
        let three = LabelArea(center: CGPoint(x: 500, y: 400), radius: 250, width: 1000, height: 800, top: 100, bottom: 170)
        let names = LabelPlacer.sides(picks, layout: layout, area: three, eachCounts: true)
        #expect(names.count == 3)
        #expect(names.allSatisfy { $0.position.y >= 100 && $0.position.y <= 170 }, "none above the top or below the bottom")
        let tall = LabelPlacer.sides(picks + picks.map { var p = $0; p.salt = 1; return p }, layout: layout, area: area, eachCounts: true)
        for side in [SunburstLabel.Place.left, .right] { #expect(tall.filter { $0.place == side }.count <= 7) }
    }

    @Test("With two halves, a name stays on its own half's side")
    func halvesKeepTheirNames() {
        // Six things at the foot of the right half. Were it one whole, the left side would take some of them.
        var files: [(String, UInt64)] = [("A/big.mov", 900 * mb), ("B/other.mov", 400 * mb)]
        for i in 1...6 { files.append(("A/s\(i).mov", UInt64(20 - i) * mb)) }
        let tree = TestTree(files)
        let layout = RingLayout.build(tree: tree, focus: 0, parts: SunburstParts(split: .band), colorer: { _ in .zero })
        let picks = (1...6).compactMap { i -> LabelPlacer.Pick? in
            layout.piece(of: tree.node("A/s\(i).mov")).map { LabelPlacer.Pick(index: $0, title: "s\(i)", value: "1 MB", score: Double(16 - i)) }
        }
        #expect(picks.count == 6 && picks.allSatisfy { (2.54 ..< .pi).contains(layout.pieces[$0.index].midAngle) })
        let names = LabelPlacer.sides(picks, layout: layout, area: area, eachCounts: true)
        #expect(!names.isEmpty && names.allSatisfy { $0.place == .right })
    }

    @Test("A side name's line starts at its own piece, not at what's outside it")
    func lineStartsAtItsPiece() throws {
        let tree = TestTree([("A/in/deep.mov", 500 * mb), ("B.mov", 300 * mb)])
        let layout = RingLayout.build(tree: tree, focus: 0, parts: tree.parts, colorer: { _ in .zero })
        let at = try #require(layout.piece(of: tree.node("A")))
        let name = try #require(
            LabelPlacer.sides([.init(index: at, title: "A", value: "1 MB", score: 1)], layout: layout, area: area, eachCounts: true).first)
        let start = try #require(name.start)
        func out(_ p: CGPoint) -> CGFloat { hypot(p.x - area.center.x, p.y - area.center.y) }
        #expect(abs(out(start) - CGFloat(layout.pieces[at].r1) * area.radius - 2) < 0.01)
        #expect(out(name.anchor) > out(start))
    }

    @Test("A name on a striped piece is light, whatever its colour")
    func stripedNamesAreLight() throws {
        let tree = TestTree([("A.mov", 500 * mb), ("B.mov", 300 * mb)])
        let picked = tree.node("A.mov")
        let layout = RingLayout.build(tree: tree, focus: 0, parts: tree.parts, colorer: { _ in SIMD3(1, 1, 1) }, marked: { $0 == picked })
        var named = LabelPlacer.Placed()
        let names = LabelPlacer.inside(layout: layout, order: LabelPlacer.order(layout), area: area, named: &named) { _ in ("Name", "1 MB") }
        let striped = try #require(names.first { $0.node == picked })
        #expect(striped.striped && !striped.dark)
        #expect(names.contains { !$0.striped && $0.dark })
    }

    @Test("Names pushed far from their pieces go, least important first")
    func farOnesGo() {
        // Twenty things in the last sixth of the right side: far more than fit near them.
        var files: [(String, UInt64)] = [("A/big.mov", 300 * mb), ("B.mov", 500 * mb)]
        for i in 1...20 { files.append(("A/s\(i).mov", UInt64(30 - i) * mb / 3)) }
        let tree = TestTree(files)
        let layout = RingLayout.build(tree: tree, focus: 0, parts: tree.parts, colorer: { _ in .zero })
        let picks = (1...20).compactMap { i -> LabelPlacer.Pick? in
            layout.piece(of: tree.node("A/s\(i).mov")).map { LabelPlacer.Pick(index: $0, title: "s\(i)", value: "1 MB", score: Double(30 - i)) }
        }
        #expect(picks.count >= 10)
        let labels = LabelPlacer.sides(picks, layout: layout, area: area, eachCounts: true)
        #expect(!labels.isEmpty && labels.count < picks.count)
        for name in labels {
            let mid = CGFloat(layout.pieces[name.pieceIndex].midAngle)
            let level = min(max(400 - cos(mid) * (250 + 26), 24), 776)
            #expect(abs(name.position.y - level) <= 35 * 2.5 + 0.01)
        }
        #expect(labels.contains { $0.title == "s1" }, "the most important is still named")
    }
}
