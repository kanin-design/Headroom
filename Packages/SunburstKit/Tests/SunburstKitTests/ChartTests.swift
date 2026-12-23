import AppKit
import Metal
import XCTest
@testable @_spi(Diagnostics) import SunburstKit

/// What a person does with the pointer, done from code, as an app or an agent would.
@MainActor
final class ChartTests: XCTestCase {
    private let mb: UInt64 = 1_000_000

    private func chart() -> (SunburstChart<TestTree>, TestTree) {
        let tree = TestTree([("Films/a.mov", 400 * mb), ("Films/b.mov", 200 * mb), ("Music/Album/1.flac", 150 * mb),
                             ("Music/Album/2.flac", 120 * mb), ("notes.txt", 30 * mb)])
        let chart = SunburstChart(tree: tree, name: { tree.nodes[Int($0)].name.isEmpty ? "All" : tree.nodes[Int($0)].name },
                                  engine: SunburstEngine(reducesMotion: { false }))
        return (chart, tree)
    }

    func testTheSummarySaysWhatIsOnTheRingBiggestFirst() {
        let (chart, tree) = chart()
        let summary = chart.summary(limit: 3)
        XCTAssertEqual(summary.focus, 0)
        XCTAssertEqual(summary.size, 900 * mb)
        XCTAssertEqual(summary.pieces.map(\.name), ["Films", "a.mov", "Music"])
        let films = summary.pieces[0]
        XCTAssertEqual(films.node, tree.node("Films"))
        XCTAssertEqual(films.share, 600.0 / 900, accuracy: 0.0001)
        XCTAssertEqual(films.ring, 0)
        XCTAssertEqual(films.to - films.from, 360 * 600.0 / 900, accuracy: 0.01, "its angle is its share of the circle")
        XCTAssertGreaterThan(summary.more, 0, "and it says how many it left out")
    }

    func testZoomingInAndOutMovesTheMiddle() {
        let (chart, tree) = chart()
        var told: [UInt32] = []
        chart.onFocus = { told.append($0) }
        chart.zoom(into: tree.node("Music"))
        // Music is nearly all one album, and the zoom still goes to Music, with the album around it.
        XCTAssertEqual(chart.focus, tree.node("Music"))
        XCTAssertEqual(chart.summary().name, "Music")
        chart.zoomOut()
        XCTAssertEqual(chart.focus, 0)
        XCTAssertEqual(told, [tree.node("Music"), 0])
    }

    func testAFileOpensInsteadOfZooming() {
        let (chart, tree) = chart()
        var opened: UInt32?
        chart.onOpen = { opened = $0 }
        chart.zoom(into: tree.node("notes.txt"))
        XCTAssertEqual(chart.focus, 0)
        XCTAssertEqual(opened, tree.node("notes.txt"))
    }

    func testAClickInTheMiddleGoesBackOut() {
        let (chart, tree) = chart()
        chart.zoom(into: tree.node("Films"))
        chart.click(at: (angle: 1, radius: 0.1), count: 1)
        XCTAssertEqual(chart.focus, 0)
    }

    func testMarkedNodesAreStriped() {
        let (chart, tree) = chart()
        chart.marked = [tree.node("Films/a.mov")]
        let marked = chart.summary().pieces.filter(\.isMarked).map(\.name)
        XCTAssertEqual(marked, ["a.mov"])
    }

    func testThePointerOnAPieceSaysWhatItIs() {
        let (chart, tree) = chart()
        guard let films = chart.engine.layout.piece(of: tree.node("Films")) else { return XCTFail("Films has a piece") }
        let p = chart.engine.layout.pieces[films]
        chart.pointerMoved(to: (angle: p.midAngle, radius: (p.r0 + p.r1) / 2))
        XCTAssertEqual(chart.hovered, tree.node("Films"))
        XCTAssertEqual(chart.readout.title, "Films")
        XCTAssertEqual(chart.readout.detail, "67% of All")
        XCTAssertEqual(chart.node(at: (angle: p.midAngle, radius: (p.r0 + p.r1) / 2)), tree.node("Films"))
        chart.pointerMoved(to: nil)
        XCTAssertNil(chart.hovered)
        XCTAssertEqual(chart.readout.title, "All")
    }

    func testThePictureHasTheRingInTheMiddle() throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil, "no GPU here")
        let (chart, _) = chart()
        let image = try XCTUnwrap(chart.picture(width: 400, height: 300))
        XCTAssertEqual(image.width, 400)
        XCTAssertEqual(image.height, 300)
        // Films, the biggest piece, starts at 12 o'clock and goes clockwise: just right of the top of the ring is lit, the
        // far corner is the dark background.
        let lit = try brightness(of: image, x: 230, y: 70), corner = try brightness(of: image, x: 3, y: 3)
        XCTAssertGreaterThan(lit, corner + 40, "a piece is drawn where Films is")
    }

    func testTheAppsOwnKeysComeFirst() throws {
        let (chart, tree) = chart()
        func press(_ code: UInt16) throws -> Bool {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                       context: nil, characters: " ", charactersIgnoringModifiers: " ",
                                                       isARepeat: false, keyCode: code))
            return chart.key(event)
        }
        var spaces = 0
        chart.onKey = { event in
            guard event.keyCode == 49 else { return false }
            spaces += 1
            return true
        }
        XCTAssertTrue(try press(49))
        XCTAssertEqual(spaces, 1)
        chart.zoom(into: tree.node("Films"))
        XCTAssertTrue(try press(53), "a key the app leaves alone is the chart's: Escape backs out")
        XCTAssertEqual(chart.focus, 0)
        chart.zoom(into: tree.node("Films"))
        chart.onKey = { _ in true }
        XCTAssertTrue(try press(53))
        XCTAssertEqual(chart.focus, tree.node("Films"), "the app took Escape")
    }

    func testWhatThePointerIsOnStaysLitThroughNewSizesAndMarks() throws {
        let (chart, tree) = chart()
        let p = chart.engine.layout.pieces[try XCTUnwrap(chart.engine.layout.piece(of: tree.node("Films")))]
        chart.pointerMoved(to: (angle: p.midAngle, radius: (p.r0 + p.r1) / 2))
        let lit = chart.engine.litPieces
        XCTAssertGreaterThan(lit, 0)
        chart.tree = tree
        XCTAssertEqual(chart.hovered, tree.node("Films"), "new sizes")
        XCTAssertEqual(chart.readout.title, "Films")
        XCTAssertEqual(chart.engine.litPieces, lit)
        chart.marked = [tree.node("Films/a.mov")]
        XCTAssertEqual(chart.hovered, tree.node("Films"), "new marks")
        XCTAssertEqual(chart.engine.litPieces, lit)
        chart.pointerMoved(to: nil)
        chart.tree = tree
        XCTAssertNil(chart.hovered)
        XCTAssertEqual(chart.engine.litPieces, 0)
    }

    func testADoubleClickActsOnce() throws {
        let (chart, tree) = chart()
        var opened: [UInt32] = []
        chart.onOpen = { opened.append($0) }
        let films = chart.engine.layout.pieces[try XCTUnwrap(chart.engine.layout.piece(of: tree.node("Films")))]
        let point: Polar = (angle: films.midAngle, radius: (films.r0 + films.r1) / 2)
        chart.click(at: point, count: 1)
        XCTAssertEqual(chart.focus, tree.node("Films"))
        chart.click(at: point, count: 2)
        XCTAssertEqual(opened, [], "the second click doesn't open what the zoom put under the pointer")
        XCTAssertEqual(chart.focus, tree.node("Films"))
        chart.click(at: (angle: 1, radius: 0.1), count: 1)
        chart.click(at: (angle: 1, radius: 0.1), count: 2)
        XCTAssertEqual(chart.focus, 0)
    }

    func testSpreadingFingersOnlyEverZoomsIn() throws {
        let (chart, tree) = chart()
        var opened: [UInt32] = []
        chart.onOpen = { opened.append($0) }
        chart.zoom(into: tree.node("Films"))
        chart.pinchOpen(at: (angle: 1, radius: 0.1))
        XCTAssertEqual(chart.focus, tree.node("Films"), "over the middle, nothing")
        let file = chart.engine.layout.pieces[try XCTUnwrap(chart.engine.layout.piece(of: tree.node("Films/a.mov")))]
        chart.pinchOpen(at: (angle: file.midAngle, radius: (file.r0 + file.r1) / 2))
        XCTAssertEqual(opened, [], "a file isn't opened")
    }

    func testBackToTheRootIsOneMove() {
        let tree = TestTree([("A/B/C/D/d1", 100 * mb), ("A/B/C/D/d2", 100 * mb), ("A/B/C/C2", 100 * mb), ("A/B/B2", 300 * mb),
                             ("A/A2", 400 * mb), ("other", 300 * mb)])
        let chart = SunburstChart(tree: tree, name: { tree.nodes[Int($0)].name }, engine: SunburstEngine(reducesMotion: { false }))
        for path in ["A", "A/B", "A/B/C", "A/B/C/D"] { chart.zoom(into: tree.node(path)) }
        var told: [UInt32] = []
        chart.onFocus = { told.append($0) }
        chart.zoomToRoot()
        XCTAssertEqual(chart.focus, 0)
        XCTAssertEqual(told, [0])
    }

    func testEachFolderOfAFolderThatIsNearlyAllOneFolderIsAPieceOfItsOwn() throws {
        let tree = TestTree([("A/B/C/x.bin", 500 * mb), ("A/B/C/y.bin", 400 * mb), ("other.bin", 300 * mb)])
        let a = tree.node("A"), b = tree.node("A/B"), c = tree.node("A/B/C")
        let chart = SunburstChart(tree: tree, name: { tree.nodes[Int($0)].name }, engine: SunburstEngine(reducesMotion: { false }))
        let layout = chart.engine.layout
        let pieces = try [a, b, c].map { try XCTUnwrap(layout.piece(of: $0)) }
        XCTAssertEqual(pieces.map { layout.pieces[$0].ring }, [0, 1, 2], "A, B and C each have a piece, one ring further out")
        let x = try XCTUnwrap(chart.summary().pieces.first { $0.node == tree.node("A/B/C/x.bin") })
        XCTAssertEqual(x.inside, c)
    }

    func testSomethingTooSmallToDrawLightsTheSmallerItemsItsIn() throws {
        var files: [(String, UInt64)] = [("big/one", 1000 * mb), ("other", 900 * mb)]
        for i in 0..<30 { files.append(("big/tiny\(i)", 1 * mb)) }
        let tree = TestTree(files)
        let chart = SunburstChart(tree: tree, name: { tree.nodes[Int($0)].name }, engine: SunburstEngine(reducesMotion: { false }))
        XCTAssertNil(chart.engine.layout.piece(of: tree.node("big/tiny3")))
        chart.highlight([tree.node("big/tiny3")])
        XCTAssertEqual(chart.engine.litPieces, 2, "the smaller items in big, and big as the way out to them")
    }

    func testPointingAtOneStretchLightsTheWholeNode() throws {
        let (_, plain) = chart()
        var tree = plain
        let films = tree.node("Films")
        tree.cut[films] = [SunburstStretch(size: 1, key: 0), SunburstStretch(size: 1, key: 1), SunburstStretch(size: 1, key: 2)]
        let chart = SunburstChart(tree: tree, name: { tree.nodes[Int($0)].name }, parts: tree.parts, engine: SunburstEngine(reducesMotion: { false }))
        let at = try XCTUnwrap(chart.engine.layout.piece(of: films))
        let second = chart.engine.layout.pieces[at + 1]
        chart.pointerMoved(to: (angle: second.midAngle, radius: (second.r0 + second.r1) / 2))
        XCTAssertEqual(chart.hovered, films)
        XCTAssertEqual(chart.engine.litPieces, 3 + 2, "all three stretches, and the two films inside")
    }

    func testASharedPieceHasABrightDashedEdge() throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil, "no GPU here")
        func total(shared: Bool) throws -> Double {
            var (_, tree) = chart()
            tree.nodes[Int(tree.node("Films"))].shared = shared
            let finished = tree
            let chart = SunburstChart(tree: finished, name: { finished.nodes[Int($0)].name }, engine: SunburstEngine(reducesMotion: { false }))
            let image = try XCTUnwrap(chart.picture(width: 400, height: 300, dithered: false))
            var sum = 0.0
            for y in stride(from: 0, to: 300, by: 3) { for x in stride(from: 0, to: 400, by: 3) { sum += try brightness(of: image, x: x, y: y) } }
            return sum
        }
        XCTAssertGreaterThan(try total(shared: true), try total(shared: false) * 1.002)
    }

    /// A tree sized by one thing can say another: here each node's text is how many files are in it.
    func testANodesOwnTextIsWrittenInPlaceOfItsSize() throws {
        var files: [(String, UInt64)] = [("Films/a.mov", 400 * mb), ("Films/b.mov", 200 * mb), ("other", 300 * mb)]
        for i in 0..<30 { files.append(("Films/tiny\(i)", 10_000)) }
        var tree = TestTree(files)
        let counting = tree
        func count(_ node: UInt32) -> Int { counting.firstChild(of: node) == 0 ? 1 : counting.children(of: node).map(count).reduce(0, +) }
        let chart = SunburstChart(tree: counting, name: { counting.nodes[Int($0)].name.isEmpty ? "All" : counting.nodes[Int($0)].name },
                                  valueText: { "\(count($0)) files" }, engine: SunburstEngine(reducesMotion: { false }))
        let summary = chart.summary(limit: 100)
        XCTAssertEqual(summary.sizeText, "33 files")
        XCTAssertEqual(summary.pieces.first { $0.name == "Films" }?.sizeText, "32 files")
        let gathered = try XCTUnwrap(summary.pieces.first(where: \.isGathered))
        XCTAssertEqual(gathered.sizeText, SunburstFormat.bytes(gathered.size), "smaller items are part of a node: their own size")

        chart.place(center: CGPoint(x: 400, y: 300), radius: 250, size: CGSize(width: 800, height: 600))
        XCTAssertTrue(chart.labels.contains { $0.title == "Films" && $0.value == "32 files" }, "\(chart.labels.map(\.value))")
        let films = try XCTUnwrap(chart.engine.layout.piece(of: tree.node("Films")))
        chart.hover(piece: films)
        XCTAssertEqual(chart.readout.text, "32 files")
        chart.hover(piece: nil)
        XCTAssertEqual(chart.readout.text, "33 files", "the middle")

        // A stretch is part of its node too.
        tree.cut[tree.node("Films")] = [SunburstStretch(size: 2, key: 0), SunburstStretch(size: 1, key: 1)]
        chart.tree = tree
        chart.parts = tree.parts
        let stretch = try XCTUnwrap(chart.engine.layout.piece(of: tree.node("Films")))
        chart.hover(piece: stretch)
        XCTAssertEqual(chart.readout.text, SunburstFormat.bytes(2))

        chart.valueText = nil
        XCTAssertEqual(chart.summary().sizeText, SunburstFormat.bytes(900 * mb + 300_000), "back to sizes")
    }

    // MARK: Numbers the tree doesn't have

    private struct Cost {
        var name: String
        var cents: UInt64 = 0
        var parts: [Cost] = []
    }

    /// A budget of two groups, and the same budget after the second group was taken out: an `ItemTree` numbers its nodes
    /// by where they are, so the smaller one has no node with the second group's numbers.
    private func budget() -> (chart: SunburstChart<ItemTree<Cost>>, smaller: ItemTree<Cost>) {
        let housing = Cost(name: "Housing", parts: [Cost(name: "Rent", cents: 50), Cost(name: "Power", cents: 30)])
        let food = Cost(name: "Food", parts: [Cost(name: "Groceries", cents: 40), Cost(name: "Lunch", cents: 20)])
        func tree(_ parts: [Cost]) -> ItemTree<Cost> { ItemTree(Cost(name: "All", parts: parts), name: \.name, size: \.cents, children: \.parts) }
        let chart = SunburstChart(tree: tree([housing, food]), engine: SunburstEngine(reducesMotion: { false }))
        return (chart, tree([housing]))
    }

    private func node(_ name: String, in chart: SunburstChart<ItemTree<Cost>>) -> UInt32 { chart.tree.nodes { $0.name == name }[0] }

    func testATreeWithoutTheNodeInTheMiddleIsDrawnFromItsRoot() {
        let (chart, smaller) = budget()
        var told: [UInt32] = []
        chart.onFocus = { told.append($0) }
        let food = node("Food", in: chart)
        chart.zoom(into: food)
        XCTAssertFalse(smaller.hasNode(food), "the smaller budget has no node with Food's number")
        chart.tree = smaller
        XCTAssertEqual(chart.focus, 0)
        XCTAssertEqual(told, [food, 0], "and the app hears the middle moved")
        XCTAssertEqual(chart.summary().name, "All")
        XCTAssertFalse(chart.engine.layout.pieces.isEmpty)
    }

    func testTheMiddleStaysWhereItIsInATreeThatHasIt() {
        let (chart, smaller) = budget()
        let housing = node("Housing", in: chart)
        chart.zoom(into: housing)
        chart.tree = smaller
        XCTAssertEqual(chart.focus, housing)
        XCTAssertEqual(chart.summary().name, "Housing")
    }

    func testAHeldOrPointedNodeTheNewTreeLacksIsLetGo() {
        let (held, smaller) = budget()
        held.hold(node("Lunch", in: held))
        XCTAssertNotNil(held.hovered)
        held.tree = smaller
        XCTAssertNil(held.hovered, "nothing is held any more")

        let (pointed, _) = budget()
        pointed.point(at: node("Groceries", in: pointed))
        XCTAssertNotNil(pointed.hovered)
        pointed.tree = smaller
        XCTAssertNil(pointed.hovered)

        // One the new tree has stays held.
        let (kept, _) = budget()
        let rent = node("Rent", in: kept)
        kept.hold(rent)
        kept.tree = smaller
        XCTAssertEqual(kept.hovered, rent)
    }

    func testANumberTheTreeDoesNotHaveDoesNothing() {
        let (chart, _) = budget()
        var opened: [UInt32] = [], told: [UInt32] = []
        chart.onOpen = { opened.append($0) }
        chart.onFocus = { told.append($0) }
        XCTAssertFalse(chart.zoom(into: 999))
        chart.setFocus(999, .plain(.settle))
        chart.setFocus(0, .outFrom(999))
        chart.hold(999)
        XCTAssertEqual(chart.focus, 0)
        XCTAssertNil(chart.hovered)
        XCTAssertEqual(opened, [])
        XCTAssertEqual(told, [0], "only the move that had somewhere to go")
    }

    func testAMoveToANodeTheTreeWasThenTakenFromGoesToTheRoot() {
        let (chart, smaller) = budget()
        var told: [UInt32] = []
        chart.onFocus = { told.append($0) }
        let food = node("Food", in: chart)
        chart.change(.settle) {
            chart.setFocus(food, .plain(.settle))
            chart.tree = smaller
        }
        XCTAssertEqual(chart.focus, 0)
        XCTAssertEqual(told, [0])
        XCTAssertEqual(chart.summary().name, "All")
    }

    func testATreeThatLooksForItsNodesIsAskedOnlyAboutWhatIsKept() {
        // A tree without an answer of its own to `hasNode` is walked from the root for each number: never for the root,
        // and not at all while nothing is kept.
        let (chart, tree) = chart()
        chart.tree = tree
        XCTAssertEqual(chart.focus, 0)
        chart.zoom(into: tree.node("Music"))
        chart.tree = tree
        XCTAssertEqual(chart.focus, tree.node("Music"), "a node the tree has, found by looking, stays in the middle")
        XCTAssertFalse(chart.zoom(into: 999))
    }

    func testAChartWithNothingOnItSaysNoRings() {
        let nothing = ItemTree(Cost(name: "All"), name: \.name, size: \.cents, children: \.parts)
        let empty = SunburstChart(tree: nothing, engine: SunburstEngine(reducesMotion: { false }))
        XCTAssertTrue(empty.engine.layout.pieces.isEmpty)
        XCTAssertEqual(empty.summary().rings, 0)
        let (chart, _) = budget()
        XCTAssertEqual(chart.summary().rings, chart.engine.layout.rings)
        XCTAssertGreaterThan(chart.summary().rings, 0)
    }

    // MARK: Two of one name

    func testTwoOfOneNameInAFolderAreTwoPieces() throws {
        func budget(coffee: UInt64) -> ItemTree<Cost> {
            let food = Cost(name: "Food", parts: [Cost(name: "Coffee", cents: coffee), Cost(name: "Coffee", cents: 400), Cost(name: "Rent", cents: 900)])
            return ItemTree(Cost(name: "All", parts: [food, Cost(name: "Car", cents: 500)]), name: \.name, size: \.cents, children: \.parts)
        }
        let tree = budget(coffee: 600)
        let chart = SunburstChart(tree: tree, engine: SunburstEngine(reducesMotion: { false }))
        let coffees = tree.nodes { $0.name == "Coffee" }
        let layout = chart.engine.layout
        let keys = try coffees.map { layout.pieces[try XCTUnwrap(layout.piece(of: $0))].key }
        XCTAssertNotEqual(keys[0], keys[1])
        XCTAssertEqual(Set(layout.pieces.map(\.key)).count, layout.pieces.count, "every piece has a key of its own")

        // Going from one to the other is heard.
        var heard: [UInt32] = []
        chart.onPoint = { if let node = $0?.node { heard.append(node) } }
        chart.point(at: coffees[0])
        chart.point(at: coffees[1])
        XCTAssertEqual(heard, coffees)
        XCTAssertEqual(chart.hovered, coffees[1])

        // Each keeps its key in a tree made again, whichever is bigger now, and a name on its own has the key it had.
        let again = budget(coffee: 100)
        XCTAssertEqual(coffees.map { again.nameKey(of: $0) }, coffees.map { tree.nameKey(of: $0) })
        let rent = tree.nodes { $0.name == "Rent" }[0]
        XCTAssertEqual(tree.nameKey(of: rent), ItemTree<Cost>.key("Rent"))
        XCTAssertEqual(tree.nameKey(of: coffees[0]), ItemTree<Cost>.key("Coffee"), "the first of a name too")
    }

    func testReadoutSplitsTheUnitOff() {
        XCTAssertEqual(SunburstNumber.split("4.2 GB").0, "4.2")
        XCTAssertEqual(SunburstNumber.split("4.2 GB").1, "GB")
        XCTAssertEqual(SunburstNumber.split("1,024").1, "", "no unit, nothing split off")
        XCTAssertEqual(SunburstNumber.split("12 3").1, "", "a number isn't a unit")
    }

    private func brightness(of image: CGImage, x: Int, y: Int) throws -> Double {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return Double(pixel[0]) + Double(pixel[1]) + Double(pixel[2])
    }

    /// Three digits and a unit, up to the largest size there is.
    func testSizesAreWrittenInThreeDigits() {
        XCTAssertEqual(SunburstFormat.bytes(0), "0 B")
        XCTAssertEqual(SunburstFormat.bytes(999), "999 B")
        let sign = SunburstFormat.decimalSign
        XCTAssertEqual(SunburstFormat.bytes(3_200_000_000), "3\(sign)20 GB")
        XCTAssertEqual(SunburstFormat.bytes(92_000_000_000), "92\(sign)0 GB")
        XCTAssertEqual(SunburstFormat.bytes(812_000_000), "812 MB")
        XCTAssertEqual(SunburstFormat.bytes(999_500_000), "1\(sign)00 GB", "what would round to four digits takes the next unit")
        XCTAssertEqual(SunburstFormat.bytes(UInt64.max), "18\(sign)4 EB")
    }
}
