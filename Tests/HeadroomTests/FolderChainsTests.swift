import SunburstKit
import XCTest

@testable import Headroom

/// View › Compact Folders: a folder that is nearly all one subfolder is drawn as one piece with it.
final class FolderChainsTests: XCTestCase {
    private let gb: UInt64 = 1_000_000_000

    private func layout(_ d: FakeDisk, focus: UInt32, chains: FolderChains?) -> RingLayout {
        RingLayout.build(tree: MapTree(d.tree, chains: chains), focus: focus, parts: d.tree.parts(.saved), colorer: { _ in .zero })
    }

    /// The disk the tests share: a chain of folders each nearly all the next, a folder that is most of one folder but not
    /// nearly all, and a folder of many.
    private func disk() -> FakeDisk {
        let d = FakeDisk()
        d.file("/Volumes/Fake/only/chain/of/folders/big.bin", 300 * gb)
        d.file("/Volumes/Fake/only/chain/of/folders/small.bin", 20 * gb)
        d.file("/Volumes/Fake/only/note.txt", 2 * gb)
        d.file("/Volumes/Fake/only/chain/side/a.bin", 3 * gb)
        d.file("/Volumes/Fake/most/inner/x.bin", 90 * gb)
        d.file("/Volumes/Fake/most/y.bin", 10 * gb)
        for i in 0..<6 { d.file("/Volumes/Fake/films/f\(i).mkv", UInt64(10 + i) * gb) }
        d.finish()
        return d
    }

    func testAFolderNearlyAllOneFolderIsOnePieceWithIt() throws {
        let d = disk()
        let chains = FolderChains(d.tree)
        let only = d.node("/Volumes/Fake/only")
        let chain = try XCTUnwrap(chains.chain(only))
        // only › chain › of › folders: each is at least 95% the next. "side" is 3 of chain's 323, so chain goes on into "of".
        XCTAssertEqual(chain.links, ["only/chain", "only/chain/of", "only/chain/of/folders"].map { d.node("/Volumes/Fake/" + $0) })
        // What's drawn inside it: the last folder's files, and what's left of each folder on the way.
        let inside = Set(chain.inside.map { d.tree.path($0) ?? "" })
        let expected = ["only/chain/of/folders/big.bin", "only/chain/of/folders/small.bin", "only/note.txt", "only/chain/side"]
        XCTAssertEqual(inside, Set(expected.map { "/Volumes/Fake/" + $0 }))
        XCTAssertEqual(chain.inside.map { d.tree.totals[Int($0)] }, chain.inside.map { d.tree.totals[Int($0)] }.sorted(by: >))

        let drawn = layout(d, focus: d.node("/Volumes/Fake"), chains: chains)
        let piece = try XCTUnwrap(drawn.piece(of: only))
        XCTAssertEqual(drawn.pieces[piece].ring, 0)
        // The folders collapsed into it have no piece of their own: they're found at its piece. What's inside is on the next ring.
        let ring = MapTree(d.tree, chains: chains)
        for link in chain.links {
            XCTAssertNil(drawn.piece(of: link))
            XCTAssertEqual(drawn.nearestPiece(to: link, tree: ring), piece)
            // It's still a node of the map: the chart, zoomed into one, isn't sent back to the root by a new map.
            XCTAssertTrue(ring.hasNode(link))
        }
        // Every number the scan gave out and none past them, answered without a walk.
        XCTAssertTrue(d.tree.hasNode(0))
        XCTAssertTrue(d.tree.hasNode(UInt32(d.tree.count - 1)))
        XCTAssertFalse(d.tree.hasNode(UInt32(d.tree.count)))
        XCTAssertFalse(ring.hasNode(UInt32(d.tree.count)))
        let big = try XCTUnwrap(drawn.piece(of: d.node("/Volumes/Fake/only/chain/of/folders/big.bin")))
        XCTAssertEqual(drawn.pieces[big].ring, 1)
        XCTAssertEqual(drawn.pieces[big].parent, Int32(piece))
        // Off, every folder is a piece of its own, on its own ring.
        let honest = layout(d, focus: d.node("/Volumes/Fake"), chains: nil)
        let rings = try ["only", "only/chain", "only/chain/of", "only/chain/of/folders"].map {
            honest.pieces[try XCTUnwrap(honest.piece(of: d.node("/Volumes/Fake/" + $0)))].ring
        }
        XCTAssertEqual(rings, [0, 1, 2, 3])
    }

    func testAFolderThatIsLessThanNearlyAllOneFolderIsNotCollapsed() {
        let d = disk()
        let chains = FolderChains(d.tree)
        // 90 of 100.
        XCTAssertNil(chains.chain(d.node("/Volumes/Fake/most")))
        XCTAssertEqual(chains.drawn(d.node("/Volumes/Fake/most/inner")), d.node("/Volumes/Fake/most/inner"))
        // With a lower share, it is.
        XCTAssertNotNil(FolderChains(d.tree, share: 0.85).chain(d.node("/Volumes/Fake/most")))
    }

    func testTheBandAroundTheDiskIsNeverCollapsed() {
        let d = FakeDisk()
        d.file("/Volumes/Fake/all/of/it.bin", 300 * gb)
        d.finish()
        let chains = FolderChains(d.tree)
        // The disk's own piece in the band is all one folder, and stays a piece of its own.
        XCTAssertNil(chains.chain(d.node("/Volumes/Fake")))
        XCTAssertNotNil(chains.chain(d.node("/Volumes/Fake/all")))
    }

    /// Turning Compact Folders on or off glides: whatever is drawn in both pictures has the same key in both.
    func testAPieceKeepsItsKeyWithFoldersCompacted() throws {
        let d = disk()
        d.file("/Volumes/Fake/only/chain/of/folders/deeper/more/z.bin", 9 * gb)
        let chains = FolderChains(d.tree)
        for focus in [0, d.node("/Volumes/Fake"), d.node("/Volumes/Fake/only")] {
            let honest = layout(d, focus: focus, chains: nil)
            let compact = layout(d, focus: focus, chains: chains)
            var same = 0
            for p in compact.pieces where !p.isSmaller {
                guard let at = honest.piece(of: p.node) else { continue }
                XCTAssertEqual(p.key, honest.pieces[at].key, d.tree.path(p.node) ?? "")
                same += 1
            }
            XCTAssertGreaterThan(same, 3)
        }
    }

    func testTheRingAsksTheChainForWhatIsInsideAndAbove() throws {
        let d = disk()
        let chains = FolderChains(d.tree)
        let tree = MapTree(d.tree, chains: chains)
        let only = d.node("/Volumes/Fake/only")
        let chain = try XCTUnwrap(chains.chain(only))
        // What's inside, in order, as the ring walks it.
        var walked: [UInt32] = []
        var c = tree.firstChild(of: only)
        while c != 0 {
            walked.append(c)
            c = tree.nextSibling(of: c)
        }
        XCTAssertEqual(walked, chain.inside)
        // Each of them, and each folder of the chain, is in `only` as the ring sees it.
        for node in chain.inside + chain.links { XCTAssertEqual(tree.parent(of: node), only) }
        // The files directly in each folder of the chain count as the chain's own.
        let own = ([only] + chain.links).reduce(UInt64(0)) { $0 + d.tree.nodes[Int($1)].bytes }
        XCTAssertEqual(tree.ownSize(of: only), own)
        // Its size is the folder's, and what's not in a chain is the map's.
        XCTAssertEqual(tree.size(of: only), d.tree.totals[Int(only)])
        let films = d.node("/Volumes/Fake/films")
        XCTAssertEqual(tree.firstChild(of: films), d.tree.nodes[Int(films)].firstChild)
        XCTAssertEqual(chains.drawn(d.node("/Volumes/Fake/only/chain/of")), only)
    }
}
