import XCTest
@testable import LumaMath

/// The horizon maths: the sign of the roll, the threshold, the crop that a
/// rotation costs, and the plan the engine acts on. These fail if the angle
/// convention or the crop formula drifts, which would tilt every photo.
final class GeometryMathTests: XCTestCase {
    private let accuracy = 1e-6

    func testLevelPhoneHasNoRoll() {
        XCTAssertEqual(GeometryMath.rollDegrees(gravityX: 0, gravityY: -1), 0, accuracy: accuracy)
    }

    func testClockwiseTiltIsPositive() {
        // 30 degrees clockwise: gravity leans to +x.
        let roll = GeometryMath.rollDegrees(gravityX: sin(.pi / 6), gravityY: -cos(.pi / 6))
        XCTAssertEqual(roll, 30, accuracy: 1e-4)
    }

    func testCounterClockwiseTiltIsNegative() {
        let roll = GeometryMath.rollDegrees(gravityX: -sin(.pi / 6), gravityY: -cos(.pi / 6))
        XCTAssertEqual(roll, -30, accuracy: 1e-4)
    }

    func testUpsideDownIsNotMistakenForLevel() {
        // Gravity along +y means the phone is upside down, not level.
        XCTAssertEqual(abs(GeometryMath.rollDegrees(gravityX: 0, gravityY: 1)), 180, accuracy: 1e-4)
    }

    func testDegenerateGravityIsZeroNotNaN() {
        XCTAssertEqual(GeometryMath.rollDegrees(gravityX: 0, gravityY: 0), 0)
        XCTAssertEqual(GeometryMath.rollDegrees(gravityX: .nan, gravityY: -1), 0)
        XCTAssertEqual(GeometryMath.rollDegrees(gravityX: .infinity, gravityY: -1), 0)
    }

    func testThresholdIgnoresNoiseAndExtremes() {
        XCTAssertFalse(GeometryMath.shouldStraighten(rollDegrees: 0))
        XCTAssertFalse(GeometryMath.shouldStraighten(rollDegrees: 0.19))
        XCTAssertTrue(GeometryMath.shouldStraighten(rollDegrees: 0.2))
        XCTAssertTrue(GeometryMath.shouldStraighten(rollDegrees: -3.5))
        XCTAssertTrue(GeometryMath.shouldStraighten(rollDegrees: 8))
        XCTAssertFalse(GeometryMath.shouldStraighten(rollDegrees: 8.01))
        XCTAssertFalse(GeometryMath.shouldStraighten(rollDegrees: .nan))
    }

    func testNoRotationKeepsTheFrame() {
        let crop = GeometryMath.uprightCrop(width: 4032, height: 3024, rollDegrees: 0)
        XCTAssertEqual(crop.width, 4032)
        XCTAssertEqual(crop.height, 3024)
    }

    func testSquareAt45DegreesKeepsOneOverRootTwo() {
        let crop = GeometryMath.uprightCrop(width: 1000, height: 1000, rollDegrees: 45)
        XCTAssertEqual(crop.width, 707)
        XCTAssertEqual(crop.height, 707)
    }

    func testSquareAt90DegreesIsUnchanged() {
        let crop = GeometryMath.uprightCrop(width: 1000, height: 1000, rollDegrees: 90)
        XCTAssertEqual(crop.width, 1000)
        XCTAssertEqual(crop.height, 1000)
    }

    func testCropKeepsTheAspectRatio() {
        let crop = GeometryMath.uprightCrop(width: 4032, height: 3024, rollDegrees: 3)
        XCTAssertLessThan(crop.width, 4032)
        XCTAssertLessThan(crop.height, 3024)
        let source = 4032.0 / 3024.0
        let result = Double(crop.width) / Double(crop.height)
        XCTAssertEqual(result, source, accuracy: 0.002)
    }

    func testCropShrinksAsTheAngleGrows() {
        var previous = GeometryMath.uprightCrop(width: 4000, height: 3000, rollDegrees: 0)
        for degrees in stride(from: 0.5, through: 8.0, by: 0.5) {
            let crop = GeometryMath.uprightCrop(width: 4000, height: 3000, rollDegrees: degrees)
            XCTAssertLessThanOrEqual(crop.width, previous.width)
            XCTAssertLessThanOrEqual(crop.height, previous.height)
            previous = crop
        }
    }

    func testCropIsSymmetricInTheSignOfTheAngle() {
        let left = GeometryMath.uprightCrop(width: 4000, height: 3000, rollDegrees: -4)
        let right = GeometryMath.uprightCrop(width: 4000, height: 3000, rollDegrees: 4)
        XCTAssertEqual(left.width, right.width)
        XCTAssertEqual(left.height, right.height)
    }

    func testCropNeverExceedsTheInputOrReturnsZero() {
        for degrees in [-179.0, -90, -45, 0, 45, 90, 179] {
            let crop = GeometryMath.uprightCrop(width: 1, height: 1, rollDegrees: degrees)
            XCTAssertEqual(crop.width, 1)
            XCTAssertEqual(crop.height, 1)
        }
        let empty = GeometryMath.uprightCrop(width: 0, height: 0, rollDegrees: 3)
        XCTAssertEqual(empty.width, 0)
        XCTAssertEqual(empty.height, 0)
    }

    // MARK: - The plan the engine acts on

    func testLevelFrameIsNotRotated() {
        XCTAssertNil(GeometryMath.straightenPlan(rollDegrees: 0, width: 4032, height: 3024))
        XCTAssertNil(GeometryMath.straightenPlan(rollDegrees: 0.1, width: 4032, height: 3024))
    }

    func testOneDegreeIsCounterRotatedAndCropped() throws {
        let plan = try XCTUnwrap(GeometryMath.straightenPlan(rollDegrees: 1, width: 4032, height: 3024))
        XCTAssertEqual(plan.rotationDegrees, -1, accuracy: 1e-9)
        // 4032 x 3024 at 1 degree keeps 3941 x 2956, computed independently.
        XCTAssertEqual(plan.width, 3941)
        XCTAssertEqual(plan.height, 2956)
        XCTAssertLessThan(plan.width, 4032)
        XCTAssertLessThan(plan.height, 3024)
    }

    func testNineDegreesIsLeftAlone() {
        XCTAssertNil(GeometryMath.straightenPlan(rollDegrees: 9, width: 4032, height: 3024))
        XCTAssertNil(GeometryMath.straightenPlan(rollDegrees: -9, width: 4032, height: 3024))
    }

    func testDisabledLeavesTheFrameAlone() {
        XCTAssertNil(GeometryMath.straightenPlan(rollDegrees: 2, width: 4032, height: 3024, enabled: false))
    }

    func testPlanNeverCropsBelowOnePixel() {
        let plan = GeometryMath.straightenPlan(rollDegrees: 1, width: 1, height: 1)
        XCTAssertEqual(plan?.width, 1)
        XCTAssertEqual(plan?.height, 1)
    }

    func testPlanMatchesTheCropMaths() {
        for degrees in [0.2, 0.5, 1.0, 3.0, 7.9, 8.0] {
            let plan = GeometryMath.straightenPlan(rollDegrees: degrees, width: 4000, height: 3000)
            let crop = GeometryMath.uprightCrop(width: 4000, height: 3000, rollDegrees: degrees)
            XCTAssertEqual(plan?.width, crop.width)
            XCTAssertEqual(plan?.height, crop.height)
            XCTAssertEqual(plan?.rotationDegrees ?? 0, -degrees, accuracy: 1e-9)
        }
    }
}
