import XCTest

@testable import Headroom

/// What the middle of the ring says a change is compared with: a point in time you can read, never "then".
final class ChangeWordsTests: XCTestCase {
    private let calendar = Calendar.current

    func testAnEarlierDayIsNamed() throws {
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 10)))
        let before = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 9)))
        let said = ChangeMap.day(before, now: now)
        XCTAssertTrue(said.contains("17"), said)
        XCTAssertFalse(said.contains("2026"), "this year's day needs no year: \(said)")
    }

    func testYesterdayIsYesterday() throws {
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 10)))
        let before = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 22)))
        XCTAssertEqual(ChangeMap.day(before, now: now), "yesterday")
    }

    func testEarlierTodayIsATime() throws {
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 15)))
        let before = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 9, minute: 5)))
        let said = ChangeMap.day(before, now: now)
        XCTAssertTrue(said.contains("9") && said.contains("05"), said)
    }

    func testAnotherYearIsGiven() throws {
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 10)))
        let before = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 12, day: 20, hour: 9)))
        XCTAssertTrue(ChangeMap.day(before, now: now).contains("2025"))
    }
}
