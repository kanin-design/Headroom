import SwiftUI
import XCTest

@testable import Headroom

/// Backup's long lists, which make the rows in sight first.
@MainActor
final class LongRowsTests: XCTestCase {
    /// Eighty rows a hundred points apart, seen through a window 800 points tall.
    private func inSight(from top: CGFloat, count: Int = 80) -> Range<Int> {
        LongList.inSight(from: top, to: top + 800, height: CGFloat(count) * 100 - 4, count: count, spacing: 4)
    }

    func testTheRowsInSightAreAlwaysMade() {
        for top in stride(from: CGFloat(-900), through: 8200, by: 37) {
            let made = LongList.made(inSight(from: top), of: 80)
            for row in 0..<80 {
                let y = CGFloat(row) * 100
                if y + 96 > top, y < top + 800 { XCTAssertTrue(made.contains(row), "row \(row) is in sight at \(top)") }
            }
            XCTAssertLessThanOrEqual(made.count, 8 + 4 * LongList.step, "at \(top)")
        }
    }

    func testAListOutOfSightKeepsAFewRowsToMeasure() {
        XCTAssertEqual(LongList.made(inSight(from: -5000), of: 80), 0..<8)
        XCTAssertEqual(LongList.made(inSight(from: 50000), of: 80), 72..<80)
    }

    /// The rows made at rest go on from those in sight until every row is there, wherever the list was left.
    func testTheOtherRowsFollowUntilAllAreMade() {
        for sight in [0..<0, 0..<24, 40..<56, 72..<80] {
            var last = LongList.made(sight, of: 80)
            for beyond in stride(from: 0, through: 80, by: LongList.step / 2) {
                let made = LongList.made(sight, beyond: beyond, of: 80)
                XCTAssertTrue(made.lowerBound <= last.lowerBound && made.upperBound >= last.upperBound)
                XCTAssertLessThanOrEqual(made.count - last.count, LongList.step)
                last = made
            }
            XCTAssertEqual(last, 0..<80)
        }
    }

    func testAListThatGotShorterMakesRowsItHas() {
        XCTAssertEqual(LongList.made(64..<80, of: 10), 2..<10)
        XCTAssertEqual(LongList.made(0..<24, of: 3), 0..<3)
        XCTAssertEqual(LongList.made(40..<72, of: 0), 0..<0)
    }

    func testNothingToMeasureIsNothingInSight() {
        XCTAssertTrue(LongList.inSight(from: 0, to: 800, height: 0, count: 0, spacing: 4).isEmpty)
        XCTAssertTrue(LongList.inSight(from: .infinity, to: .infinity, height: 800, count: 8, spacing: 4).isEmpty)
    }

    private struct Row: View {
        let number: Int
        var body: some View {
            ListRow(title: "File \(number).mov", detail: "~/Movies", trailing: "1.20 GB") { TickMark(false, color: Kit.blue) }
        }
    }

    private func height(_ view: some View) -> CGFloat {
        let host = NSHostingView(rootView: view.frame(width: 360))
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    /// Whichever rows are made, the list is as tall as one that makes them all, so nothing around it moves.
    func testItTakesTheRoomPlainRowsDo() {
        for count in [1, 2, 9, 80] {
            let numbers = Array(0..<count)
            let plain = height(PanelSection(title: "Large Files") { ForEach(numbers, id: \.self) { Row(number: $0) } })
            for sight in [0..<0, 0..<24, 40..<56, 72..<80] {
                let long = height(PanelSection(title: "Large Files") { LongRows(numbers, id: \.self, inSight: sight) { Row(number: $0) } })
                XCTAssertEqual(long, plain, accuracy: 0.01, "\(count) rows, \(sight) in sight")
            }
        }
    }
}
