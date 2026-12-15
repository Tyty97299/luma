import XCTest
@testable import LumaMath

/// Orientation and straightening geometry for all four interface orientations.
final class OrientationMathTests: XCTestCase {
    private let sensorWidth = 4032
    private let sensorHeight = 3024

    func testVideoAnglesAndFrameOffsets() {
        XCTAssertEqual(CaptureOrientation.portrait.videoRotationAngle, 90)
        XCTAssertEqual(CaptureOrientation.landscapeLeft.videoRotationAngle, 180)
        XCTAssertEqual(CaptureOrientation.landscapeRight.videoRotationAngle, 0)
        XCTAssertEqual(CaptureOrientation.portraitUpsideDown.videoRotationAngle, 270)

        XCTAssertEqual(CaptureOrientation.portrait.frameRollOffsetDegrees, 0, accuracy: 1e-9)
        XCTAssertEqual(CaptureOrientation.landscapeLeft.frameRollOffsetDegrees, 90, accuracy: 1e-9)
        XCTAssertEqual(CaptureOrientation.landscapeRight.frameRollOffsetDegrees, -90, accuracy: 1e-9)
        XCTAssertEqual(abs(CaptureOrientation.portraitUpsideDown.frameRollOffsetDegrees), 180, accuracy: 1e-9)
    }

    func testLevelInEveryOrientationHasZeroResidualRoll() {
        XCTAssertEqual(CaptureOrientation.portrait.residualRollDegrees(rawRollDegrees: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(CaptureOrientation.landscapeLeft.residualRollDegrees(rawRollDegrees: 90), 0, accuracy: 1e-9)
        XCTAssertEqual(CaptureOrientation.landscapeRight.residualRollDegrees(rawRollDegrees: -90), 0, accuracy: 1e-9)
        XCTAssertEqual(CaptureOrientation.portraitUpsideDown.residualRollDegrees(rawRollDegrees: 180), 0, accuracy: 1e-9)
        XCTAssertEqual(CaptureOrientation.portraitUpsideDown.residualRollDegrees(rawRollDegrees: -180), 0, accuracy: 1e-9)
    }

    func testResidualRollKeepsSmallTiltInEveryOrientation() {
        let cases: [(CaptureOrientation, Double)] = [
            (.portrait, 0),
            (.landscapeLeft, 90),
            (.landscapeRight, -90),
            (.portraitUpsideDown, 180)
        ]
        for (orientation, levelRoll) in cases {
            for tilt in [-3.0, -0.1, 0.0, 0.15, 2.5, 8.0, 9.0] {
                let residual = orientation.residualRollDegrees(rawRollDegrees: levelRoll + tilt)
                XCTAssertEqual(residual, tilt, accuracy: 1e-9,
                               "\(orientation) tilt \(tilt)")
            }
        }
    }

    func testUprightDimensionsForAllFourOrientations() {
        XCTAssertEqual(CaptureOrientation.portrait.uprightDimensions(sensorWidth: sensorWidth, sensorHeight: sensorHeight).width, sensorHeight)
        XCTAssertEqual(CaptureOrientation.portrait.uprightDimensions(sensorWidth: sensorWidth, sensorHeight: sensorHeight).height, sensorWidth)
        XCTAssertEqual(CaptureOrientation.landscapeLeft.uprightDimensions(sensorWidth: sensorWidth, sensorHeight: sensorHeight).width, sensorWidth)
        XCTAssertEqual(CaptureOrientation.landscapeLeft.uprightDimensions(sensorWidth: sensorWidth, sensorHeight: sensorHeight).height, sensorHeight)
        XCTAssertEqual(CaptureOrientation.landscapeRight.uprightDimensions(sensorWidth: sensorWidth, sensorHeight: sensorHeight).width, sensorWidth)
        XCTAssertEqual(CaptureOrientation.landscapeRight.uprightDimensions(sensorWidth: sensorWidth, sensorHeight: sensorHeight).height, sensorHeight)
        XCTAssertEqual(CaptureOrientation.portraitUpsideDown.uprightDimensions(sensorWidth: sensorWidth, sensorHeight: sensorHeight).width, sensorHeight)
        XCTAssertEqual(CaptureOrientation.portraitUpsideDown.uprightDimensions(sensorWidth: sensorWidth, sensorHeight: sensorHeight).height, sensorWidth)
    }

    func testPlanBakesOrientationAndStraighteningOnce() {
        let levels: [(CaptureOrientation, Double)] = [
            (.portrait, 0),
            (.landscapeLeft, 90),
            (.landscapeRight, -90),
            (.portraitUpsideDown, 180)
        ]
        for (orientation, levelRoll) in levels {
            let untouched = OrientationMath.plan(orientation: orientation,
                                                 sensorWidth: sensorWidth,
                                                 sensorHeight: sensorHeight,
                                                 rawRollDegrees: levelRoll + 3.0,
                                                 straightenEnabled: false)
            XCTAssertEqual(untouched.clockwiseDegrees, orientation.videoRotationAngle, accuracy: 1e-9)
            XCTAssertEqual(untouched.width, orientation.uprightDimensions(sensorWidth: sensorWidth, sensorHeight: sensorHeight).width)
            XCTAssertEqual(untouched.height, orientation.uprightDimensions(sensorWidth: sensorWidth, sensorHeight: sensorHeight).height)

            for tilt in [-4.0, -3.0, -0.1, 0.0, 0.15, 3.0, 5.0, 8.0, 12.0] {
                let plan = OrientationMath.plan(orientation: orientation,
                                                sensorWidth: sensorWidth,
                                                sensorHeight: sensorHeight,
                                                rawRollDegrees: levelRoll + tilt,
                                                straightenEnabled: true)
                let upright = orientation.uprightDimensions(sensorWidth: sensorWidth, sensorHeight: sensorHeight)
                XCTAssertEqual(plan.geometryRollDegrees, tilt, accuracy: 1e-9)
                let expectedClockwise = OrientationMath.normalizePositiveDegrees(orientation.videoRotationAngle + tilt)
                switch plan.straighten {
                case .rotate(let straightenPlan):
                    let crop = GeometryMath.uprightCrop(width: upright.width, height: upright.height, rollDegrees: tilt)
                    XCTAssertEqual(plan.width, crop.width)
                    XCTAssertEqual(plan.height, crop.height)
                    XCTAssertEqual(plan.clockwiseDegrees, expectedClockwise, accuracy: 1e-9)
                    XCTAssertEqual(plan.coreImageRotationDegrees,
                                   OrientationMath.normalizeDegrees(-expectedClockwise), accuracy: 1e-9)
                case .alreadyLevel, .pastRange, .off:
                    XCTAssertEqual(plan.clockwiseDegrees, orientation.videoRotationAngle, accuracy: 1e-9)
                    XCTAssertEqual(plan.width, upright.width)
                    XCTAssertEqual(plan.height, upright.height)
                    XCTAssertEqual(plan.coreImageRotationDegrees, OrientationMath.normalizeDegrees(-orientation.videoRotationAngle), accuracy: 1e-9)
                }
            }
        }
    }
}
