import XCTest

@testable import Headroom

/// Something on a list that was deleted outside Headroom leaves the list, instead of staying on it as "Not found".
final class GoneElsewhereTests: XCTestCase {
    private var root = ""

    override func setUpWithError() throws {
        root = NSTemporaryDirectory() + "HeadroomGoneTests-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        chmod(root + "/locked", 0o755)
        try? FileManager.default.removeItem(atPath: root)
    }

    private func item(_ id: String, _ paths: [String], step: PlanStep = .trash) -> PlanItem {
        PlanItem(id: id, title: id, note: "", tierRaw: Tier.yourCall.rawValue, paths: paths, step: step)
    }

    func testADeletedItemLeavesAndAGroupKeepsWhatsLeft() {
        var plan = PlanList()
        plan.items = [
            item("leftover:a.dmg", ["/x/a.dmg"]),
            item("group:Logs", ["/x/Logs/One", "/x/Logs/Two", "/x/Logs/Three"]),
            item("cache", ["/x/cache"]),
            item(PlanItem.trashID, ["/x/.Trash"], step: .emptyTrash),
        ]
        let there: Set = ["/x/Logs/One", "/x/Logs/Three", "/x/cache"]
        let changed = plan.dropGone(plan.items.map(\.id)) { there.contains($0) }
        XCTAssertEqual(Set(changed), ["leftover:a.dmg", "group:Logs"])
        XCTAssertNil(plan.item("leftover:a.dmg"))
        XCTAssertEqual(plan.item("group:Logs")?.paths, ["/x/Logs/One", "/x/Logs/Three"])
        XCTAssertEqual(plan.item("cache")?.paths, ["/x/cache"])
        XCTAssertNotNil(plan.item(PlanItem.trashID), "the Trash is emptied, not looked for")
    }

    func testABackupSelectionLosesWhatWasDeleted() {
        var state = BackupState()
        state.items = ["/x/a.mkv", "/x/b.mkv"].map { BackupItem(path: $0, title: $0, bytes: 20_000_000) }
        XCTAssertTrue(state.dropGone { $0 == "/x/a.mkv" })
        XCTAssertEqual(state.items.map(\.path), ["/x/b.mkv"])
        XCTAssertFalse(state.dropGone { _ in false })
    }

    func testOnlyWhatIsReallyMissingIsGone() throws {
        let file = root + "/film.dmg"
        FileManager.default.createFile(atPath: file, contents: Data("x".utf8))
        XCTAssertFalse(PathMath.isGone(file))
        try FileManager.default.removeItem(atPath: file)
        XCTAssertTrue(PathMath.isGone(file))
        XCTAssertTrue(PathMath.isGone(file + "/inside"), "a folder that became nothing")

        // A disk that isn't plugged in: what's on it isn't gone.
        XCTAssertFalse(PathMath.isGone("/Volumes/HeadroomNoSuchDisk-\(UUID().uuidString)/film.mkv"))

        // A folder that can't be read isn't the same as an empty one.
        let locked = root + "/locked"
        try FileManager.default.createDirectory(atPath: locked, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: locked + "/kept.mov", contents: Data("x".utf8))
        XCTAssertEqual(chmod(locked, 0o000), 0)
        XCTAssertFalse(PathMath.isGone(locked + "/kept.mov"))
    }
}
