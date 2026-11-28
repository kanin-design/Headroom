import XCTest

@testable import Headroom

/// The name of the folder in the middle of the ring is cut as the ring cuts names, around what tells it apart.
@MainActor
final class CentreNameTests: XCTestCase {
    func testAFolderIsCutAmongItsNeighbours() {
        let disk = FakeDisk()
        for e in 1...4 { _ = disk.file("/Volumes/Fake/TV/Northwater Mysteries (2021) - S01E0\(e) - 1080p WEB-DL/a.mkv", UInt64(e) * 1_000_000) }
        disk.finish()
        let tree = disk.tree
        let folder = disk.node("/Volumes/Fake/TV/Northwater Mysteries (2021) - S01E02 - 1080p WEB-DL")
        let forms = CentreNames.forms(of: folder, in: tree, name: tree.name)
        XCTAssertEqual(forms.first, "Northwater Mysteries (2021) - S01E02 - 1080p WEB-DL", "the whole name first")
        XCTAssertEqual(forms.dropFirst().first, "Northwater…S01E02 - 1080p WEB-DL", "then cut where its neighbours say the same")
        XCTAssertTrue(forms.allSatisfy { $0.contains("S01E02") }, "what tells it apart stays")
        XCTAssertEqual(CentreNames.forms(of: folder, in: tree, name: tree.name), forms, "the same again, from what was kept")
    }

    func testAFolderAloneIsWhole() {
        let disk = FakeDisk()
        _ = disk.file("/Volumes/Fake/Projects/Lantern Harbour Restoration Archive/a.mov", 1_000_000)
        disk.finish()
        let folder = disk.node("/Volumes/Fake/Projects/Lantern Harbour Restoration Archive")
        XCTAssertEqual(CentreNames.forms(of: folder, in: disk.tree, name: disk.tree.name), ["Lantern Harbour Restoration Archive"])
        XCTAssertEqual(CentreNames.forms(of: 0, in: disk.tree, name: { _ in "Fake" }), ["Fake"], "the top of the disk is never cut")
    }
}
