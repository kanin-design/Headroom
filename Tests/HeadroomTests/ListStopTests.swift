import SwiftUI
import XCTest

@testable import Headroom

/// The rows the keyboard stops at in the inspector's list, in the order they're shown.
final class ListStopTests: XCTestCase {
    private func row(_ id: String, bytes: UInt64 = 1_000_000_000) -> WinRow {
        WinRow(
            id: id, title: id, subtitle: "", detail: "", tier: .rebuilds, nodes: [1], bytes: bytes, paperBytes: bytes, action: .trash,
            command: nil, bundleID: nil)
    }

    private func box(_ id: String, _ rows: [WinRow], kids: [Box] = [], oneThing: Bool = false) -> Box {
        var box = Box(id: id, title: id, detail: "", color: Palette.Box.quick, rows: rows)
        box.kids = kids
        box.isOneThing = oneThing
        return box
    }

    func testAClosedBoxIsOneStopAndAnOpenOneHasItsThingsToo() {
        let boxes = [box("caches", [row("a"), row("b")]), box("one", [row("c")], oneThing: true)]
        XCTAssertEqual(ListStop.all(in: boxes, open: [], listedInFull: []).map(\.id), ["caches", "one"])
        XCTAssertEqual(ListStop.all(in: boxes, open: ["caches"], listedInFull: []).map(\.id), ["caches", "caches/a", "caches/b", "one"])
    }

    func testOnlyWhatsListedIsAStop() {
        let many = box("many", (1...40).map { row("r\($0)") })
        let short = ListStop.all(in: [many], open: ["many"], listedInFull: []).count
        XCTAssertEqual(short, 1 + many.listed(inFull: false).count)
        XCTAssertLessThan(short, 41)
        XCTAssertEqual(ListStop.all(in: [many], open: ["many"], listedInFull: ["many"]).count, 41)
    }

    func testABoxInsideABoxOpensInItsPlace() {
        let parent = box("parent", [row("a"), row("b")], kids: [box("kid", [row("a")]), box("other", [row("b")])])
        XCTAssertEqual(
            ListStop.all(in: [parent], open: ["parent", "kid"], listedInFull: []).map(\.id), ["parent", "kid", "kid/a", "other"])
    }

    func testTheSameThingInTwoBoxesIsTwoStops() {
        let boxes = [box("agent", [row("a"), row("b")]), box("caches", [row("a"), row("c")])]
        let ids = ListStop.all(in: boxes, open: ["agent", "caches"], listedInFull: []).map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testWhatGrewAndShrankInOneFolderAreTwoStops() {
        let grew = ChangeRow(node: 7, title: "Films", subtitle: "~", delta: 5)
        let shrank = ChangeRow(node: 7, title: "Films", subtitle: "~", delta: -5)
        XCTAssertNotEqual(ListStop.change(grew).id, ListStop.change(shrank).id)
    }
}

/// Names and words that were wrong before: whose cache it is, one week, folders with one name, an external disk.
final class ShownNamesTests: XCTestCase {
    func testAnUpdatersCacheIsNamedForItsApp() {
        XCTAssertEqual(Wins.cacheOwner(forFolder: "Slack.ShipIt"), "Slack updater")
        XCTAssertEqual(Wins.cacheOwner(forFolder: "Slack"), "Slack")
        XCTAssertEqual(Wins.appName(forFolder: "Slack.ShipIt"), "Slack", "it's Slack that's open")
    }

    func testOneWeekAndOneDay() {
        XCTAssertEqual(UIText.Middle.freeChangeInWeeks("2 GB", 1), "2 GB in 1 week")
        XCTAssertEqual(UIText.Middle.freeChangeInWeeks("2 GB", 2), "2 GB in 2 weeks")
        XCTAssertEqual(UIText.Middle.freeChangeInDays("2 GB", 1), "2 GB in 1 day")
    }

    func testFoldersWithOneNameAreToldApart() {
        let d = FakeDisk()
        for folder in ["one/media/blobs", "two/media/blobs", "exports"] { d.file("/Volumes/Fake/\(folder)/x", 1_000_000) }
        d.finish()
        let ids = ["one/media/blobs", "two/media/blobs", "exports"].map { d.node("/Volumes/Fake/" + $0) }
        let names = CopiesMap.folderNames(ids, in: d.tree)
        XCTAssertEqual(names[ids[2]], "exports")
        XCTAssertNotEqual(names[ids[0]], names[ids[1]])
        XCTAssertTrue(names[ids[0]]?.contains("one") == true && names[ids[1]]?.contains("two") == true, "\(names)")
    }

    func testAnExternalDiskIsCalledByItsName() {
        XCTAssertEqual(SourceName(of: "/Users/me/film.mkv"), .mac)
        XCTAssertEqual(SourceName(of: "/Volumes/Films/film.mkv").inText, "Films")
        XCTAssertEqual(PairPlace.onlyMac.title(drive: "Spare", source: SourceName(disk: "Films")), "Only on Films")
        XCTAssertEqual(PairPlace.onlyMac.title(drive: "Spare"), "Only on this Mac")
    }

    func testDecimalsFollowTheRegion() {
        XCTAssertEqual(formatBytes(2_880_000_000), "2\(Locale.current.decimalSeparator ?? ".")88 GB")
    }
}

/// The window's layout and the panel's tints.
final class PanelLookTests: XCTestCase {
    @MainActor func testTheInspectorGivesWayToTheNarrowestMap() {
        for window in stride(from: RootView.mapMinWidth + RootView.inspectorMinWidth, through: 1800, by: 1) {
            let widest = RootView.inspectorWidest(in: window)
            XCTAssertGreaterThanOrEqual(widest, RootView.inspectorMinWidth)
            XCTAssertLessThanOrEqual(widest + RootView.mapMinWidth, window, "wider than the window at \(window)")
        }
    }

    func testIncreaseContrastRaisesTheFaintText() {
        let ordinary = EnvironmentValues()
        var increased = EnvironmentValues()
        increased._colorSchemeContrast = .increased
        let faint: [(Color, Float)] = [
            (Kit.Text.tertiary, 0.5), (Kit.Text.faint, 0.46), (Kit.Text.quaternary, 0.35), (Kit.Fill.hairline, 0.07),
        ]
        for (colour, plain) in faint {
            XCTAssertEqual(colour.resolve(in: ordinary).opacity, plain, accuracy: 0.001)
            XCTAssertGreaterThan(colour.resolve(in: increased).opacity, plain + 0.2)
        }
    }
}
