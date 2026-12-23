import XCTest

@testable import Headroom

/// Where the ring sits in the map: it never jumps or gets smaller as the window gets wider, and it sits under the toolbar.
final class RingPlaceTests: XCTestCase {
    func testTheRingNeverShrinksOrJumpsAsTheMapWidens() {
        for height in [620.0, 672, 900, 1200] {
            var last: RingGeometry?
            for width in stride(from: 320.0, through: 2400, by: 0.5) {
                let ring = RingGeometry.make(size: CGSize(width: width, height: height), toolbar: 52)
                if let last {
                    XCTAssertGreaterThanOrEqual(ring.radius, last.radius - 0.0001, "smaller at \(width) × \(height)")
                    XCTAssertLessThanOrEqual(ring.radius - last.radius, 0.5, "a jump at \(width) × \(height)")
                }
                last = ring
            }
        }
    }

    func testTheSideRoomGrowsSmoothlyAndNeverFasterThanHalfTheWidth() {
        var last = RingGeometry.sideRoom(mapWidth: 300)
        for width in stride(from: 300.5, through: 2000, by: 0.5) {
            let side = RingGeometry.sideRoom(mapWidth: width)
            XCTAssertGreaterThanOrEqual(side, last, "less room at \(width)")
            XCTAssertLessThanOrEqual(side - last, 0.25 + 0.0001, "faster than half the width at \(width)")
            last = side
        }
        XCTAssertEqual(RingGeometry.sideRoom(mapWidth: 600), 40)
        XCTAssertEqual(RingGeometry.sideRoom(mapWidth: 1056), 168)
        // The names at the sides need more than 100 points, also on the narrowest map beside the inspector.
        XCTAssertGreaterThan(RingGeometry.sideRoom(mapWidth: RootView.mapMinWidth), 100)
    }

    func testTheRingSitsUnderTheToolbarAndMovesUpWithoutOne() {
        let size = CGSize(width: 1056, height: 900)
        let under = RingGeometry.make(size: size, toolbar: 52), bare = RingGeometry.make(size: size, toolbar: 0)
        XCTAssertEqual(under.top, 60)
        XCTAssertLessThan(bare.center.y, under.center.y)
        XCTAssertGreaterThanOrEqual(bare.radius, under.radius)
    }
}
