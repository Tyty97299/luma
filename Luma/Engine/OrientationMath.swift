import Foundation
#if canImport(CoreImage)
import CoreImage
import CoreGraphics
#endif

/// The four interface orientations the app supports. The names match
/// `UIInterfaceOrientation` (the interface, not the raw device gravity axes):
/// `landscapeLeft` has the Home button on the left.
///
/// Foundation only, so `swift test` builds it as part of `LumaMath` and the app
/// target compiles the same file.
enum CaptureOrientation: String, CaseIterable, Hashable, Sendable {
    case portrait
    case landscapeLeft
    case landscapeRight
    case portraitUpsideDown

    /// Clockwise rotation, in degrees, that turns the camera's native sensor
    /// image into an upright image for this orientation. The back camera's
    /// native sensor image is upright with the Home button on the right
    /// (`landscapeRight`), so that orientation needs no rotation. The same
    /// angle goes to the capture and preview connections.
    var videoRotationAngle: Double {
        switch self {
        case .portrait: 90
        case .landscapeLeft: 180
        case .landscapeRight: 0
        case .portraitUpsideDown: 270
        }
    }

    /// Rotation of the interface frame from portrait: 0 in portrait, positive
    /// when the phone is turned clockwise (Home button on the left), negative
    /// when turned counterclockwise (Home button on the right).
    var frameRollOffsetDegrees: Double {
        OrientationMath.normalizeDegrees(videoRotationAngle - 90)
    }

    /// The roll left in the upright frame: the gravity roll minus the roll of
    /// the interface frame. In landscape this keeps straightening measured
    /// against the horizon the user sees, not against portrait.
    func residualRollDegrees(rawRollDegrees: Double) -> Double {
        OrientationMath.normalizeDegrees(rawRollDegrees - frameRollOffsetDegrees)
    }

    /// Upright image size before straightening. A 90 or 270 degree turn swaps
    /// the sensor's width and height.
    func uprightDimensions(sensorWidth: Int, sensorHeight: Int) -> (width: Int, height: Int) {
        let quarter = Int((videoRotationAngle / 90).rounded()) % 2 == 1
        return quarter ? (max(0, sensorHeight), max(0, sensorWidth))
            : (max(0, sensorWidth), max(0, sensorHeight))
    }
}

/// One rotation for the whole photo: orientation and straightening combined.
/// The engine transforms the sensor image with this plan once; it never
/// orients the frame and then rotates it a second time.
struct UprightPlan: Equatable, Sendable {
    let orientation: CaptureOrientation
    /// Upright frame size before the straightening crop.
    let uprightWidth: Int
    let uprightHeight: Int
    /// Horizon tilt in the upright frame, in degrees.
    let geometryRollDegrees: Double
    let straighten: GeometryMath.StraightenDecision
    /// The single clockwise rotation baked into the pixels, in 0..<360.
    let clockwiseDegrees: Double
    /// Final saved pixel size.
    let width: Int
    let height: Int

    /// `CGAffineTransform(rotationAngle:)` uses positive angles counterclockwise.
    var coreImageRotationDegrees: Double {
        OrientationMath.normalizeDegrees(-clockwiseDegrees)
    }
}

/// Orientation and straightening geometry shared by the capture layer, the
/// engine and the tests.
enum OrientationMath {
    /// Folds an angle into -180...180.
    static func normalizeDegrees(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        var degrees = value.truncatingRemainder(dividingBy: 360)
        if degrees <= -180 { degrees += 360 }
        if degrees > 180 { degrees -= 360 }
        return degrees
    }

    /// Folds an angle into 0..<360.
    static func normalizePositiveDegrees(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        let degrees = value.truncatingRemainder(dividingBy: 360)
        return degrees < 0 ? degrees + 360 : degrees
    }

    /// The one plan the engine applies to a sensor-native frame.
    static func plan(orientation: CaptureOrientation,
                     sensorWidth: Int,
                     sensorHeight: Int,
                     rawRollDegrees: Double,
                     straightenEnabled: Bool) -> UprightPlan {
        let upright = orientation.uprightDimensions(sensorWidth: sensorWidth, sensorHeight: sensorHeight)
        let geometryRoll = orientation.residualRollDegrees(rawRollDegrees: rawRollDegrees)
        let straighten = GeometryMath.straightenDecision(rollDegrees: geometryRoll,
                                                         width: upright.width,
                                                         height: upright.height,
                                                         enabled: straightenEnabled)
        let crop = straighten.plan
        let extraClockwise = crop.map { -$0.rotationDegrees } ?? 0
        let clockwise = normalizePositiveDegrees(orientation.videoRotationAngle + extraClockwise)
        return UprightPlan(orientation: orientation,
                           uprightWidth: upright.width,
                           uprightHeight: upright.height,
                           geometryRollDegrees: geometryRoll,
                           straighten: straighten,
                           clockwiseDegrees: clockwise,
                           width: crop?.width ?? upright.width,
                           height: crop?.height ?? upright.height)
    }

    #if canImport(CoreImage)
    /// Applies orientation and straightening as one rotation about the frame
    /// centre, then takes the centred upright crop. CoreImage composes these
    /// transforms lazily, so the single render samples the sensor image once.
    static func uprightImage(_ image: CIImage, plan: UprightPlan) -> CIImage {
        let radians = plan.coreImageRotationDegrees * .pi / 180
        let rotated = image.transformed(by: CGAffineTransform(rotationAngle: CGFloat(radians)))
        let centre = CGPoint(x: rotated.extent.midX, y: rotated.extent.midY)
        let rect = CGRect(x: (centre.x - CGFloat(plan.width) / 2).rounded(),
                          y: (centre.y - CGFloat(plan.height) / 2).rounded(),
                          width: CGFloat(plan.width),
                          height: CGFloat(plan.height))
        return rotated.cropped(to: rect)
            .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
    }
    #endif
}
