import XCTest
@testable import LumaMath

/// The tone curve must never go down, must start at black, and must end near
/// white. A monotonicity failure here is a visible band or a crushed highlight.
final class ToneCurveTests: XCTestCase {
    func testCurveIsMonotonic() {
        var previous = ColorScience.filmic(0)
        var value = 0.0
        while value <= 4.0 {
            let current = ColorScience.filmic(value)
            XCTAssertGreaterThanOrEqual(current, previous, "The curve went down at \(value)")
            previous = current
            value += 0.01
        }
    }

    func testEndpoints() {
        XCTAssertEqual(ColorScience.filmic(0), 0, accuracy: 1e-9)
        let nearWhite = ColorScience.filmic(4)
        XCTAssertGreaterThan(nearWhite, 0.98)
        XCTAssertLessThanOrEqual(nearWhite, 1.0)
        XCTAssertEqual(ColorScience.filmic(-1), 0, accuracy: 1e-9)
    }

    func testMiddleGreyStaysInTheDisplayRange() {
        // 18% grey is the photographic middle. It must land near the middle of
        // the display curve, not at 0.18 and not at 0.8.
        let middle = ColorScience.filmic(0.18)
        XCTAssertEqual(middle, 0.516, accuracy: 0.03)
    }

    func testCurvePointsIncrease() {
        let points = ColorScience.toneCurvePoints()
        XCTAssertEqual(points.count, 5)
        XCTAssertEqual(points.first?.x, 0)
        XCTAssertEqual(points.last?.x, 1)
        var previousY = -1.0
        for point in points {
            XCTAssertGreaterThan(point.y, previousY)
            previousY = point.y
        }
    }
}
