import XCTest

@testable import Headroom

final class ScanBenchmarkTests: XCTestCase {
    func testCompletedBetweenSamplesIsReportedAsComplete() {
        let short = ScanBenchmark.Progress(readings: [], bytes: 9, duration: 0.015)
        XCTAssertEqual(short.seconds(toFraction: 0.99), short.duration)
        XCTAssertEqual(short.percentAfterASecond, 100)
        let long = ScanBenchmark.Progress(readings: [(0.8, 50), (1.02, 84)], bytes: 100, duration: 1.03)
        XCTAssertEqual(long.seconds(toFraction: 0.5), 0.8)
        XCTAssertEqual(long.seconds(toFraction: 0.99), long.duration)
        XCTAssertEqual(long.percentAfterASecond, 84)
        let empty = ScanBenchmark.Progress(readings: [], bytes: 0, duration: 1.1)
        XCTAssertEqual(empty.seconds(toFraction: 0.5), 0)
        XCTAssertEqual(empty.percentAfterASecond, 100)
    }
}
