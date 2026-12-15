import Foundation

/// Geometry the camera and the engine share, and that the tests can check
/// without a device: the roll of the phone from gravity, the largest upright
/// crop that survives a rotation, and the decision the engine acts on.
///
/// Foundation only, so `swift test` builds it as part of `LumaMath` and the app
/// target compiles the same file.
enum GeometryMath {
    /// Inside this many degrees the frame is level. It is the noise floor of
    /// the gyro, not a judgement about the photo.
    static let minimumStraighten = 0.2
    /// Past this the crop would throw away too much of the picture.
    static let maximumStraighten = 8.0

    /// Roll of the phone in degrees, from the gravity vector in the device
    /// frame. Zero is level. Positive means the phone is turned clockwise when
    /// the screen is seen from the front, so the horizon in the photo leans the
    /// other way.
    static func rollDegrees(gravityX: Double, gravityY: Double) -> Double {
        guard gravityX.isFinite, gravityY.isFinite else { return 0 }
        let length = (gravityX * gravityX + gravityY * gravityY).squareRoot()
        guard length > 1e-6 else { return 0 }
        // Gravity points along -y when the phone is level.
        let radians = atan2(gravityX, -gravityY)
        return radians * 180 / .pi
    }

    /// True when the roll is worth correcting: past the noise floor of the
    /// sensor, and inside the range where the crop still keeps most of the
    /// frame. A 10 degree correction throws away too much.
    static func shouldStraighten(rollDegrees: Double,
                                 minimum: Double = 0.2,
                                 maximum: Double = 8) -> Bool {
        guard rollDegrees.isFinite else { return false }
        let magnitude = abs(rollDegrees)
        return magnitude >= minimum && magnitude <= maximum
    }

    /// The largest centred rectangle with the same aspect ratio that fits
    /// inside a `width` x `height` frame rotated by `rollDegrees`.
    ///
    /// Returns whole pixels and never more than the input. At zero degrees the
    /// frame is unchanged; at 45 degrees a square keeps 1/sqrt(2) of its side.
    static func uprightCrop(width: Int, height: Int,
                            rollDegrees: Double) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (0, 0) }
        guard rollDegrees.isFinite else { return (width, height) }

        // A rotation past 90 degrees is the same crop as its mirror, and the
        // cosine changes sign there, so fold the angle into 0...90 first.
        let full = abs(rollDegrees).truncatingRemainder(dividingBy: 180)
        let folded = full > 90 ? 180 - full : full
        let angle = folded * .pi / 180
        guard angle > 1e-9 else { return (width, height) }

        let w = Double(width)
        let h = Double(height)
        let c = cos(angle)
        let s = sin(angle)
        // A rectangle of size (k*w, k*h) rotated by the angle has a bounding
        // box of (k*(w*c + h*s), k*(w*s + h*c)). Both must fit in (w, h).
        let scale = min(w / (w * c + h * s), h / (w * s + h * c))
        guard scale.isFinite, scale > 0 else { return (width, height) }

        // Round to the nearest pixel: cos(90 degrees) is not exactly zero, and
        // flooring would turn a square at 90 degrees into 999 pixels.
        let newWidth = min(width, max(1, Int((w * scale).rounded())))
        let newHeight = min(height, max(1, Int((h * scale).rounded())))
        return (newWidth, newHeight)
    }

    /// What the engine should do about the horizon for one photo.
    struct StraightenPlan: Equatable {
        /// Rotation to apply to the image, in degrees. The opposite of the
        /// phone roll, so a clockwise tilt is turned back.
        var rotationDegrees: Double
        /// The upright crop, in pixels, after the rotation.
        var width: Int
        var height: Int
    }

    /// The plan for one photo, or nil when the frame must be left alone:
    /// switched off, level within the noise floor, or tilted past the range
    /// where a crop still keeps most of the picture.
    static func straightenPlan(rollDegrees: Double, width: Int, height: Int,
                               enabled: Bool = true) -> StraightenPlan? {
        guard enabled, width > 0, height > 0,
              shouldStraighten(rollDegrees: rollDegrees) else { return nil }
        let crop = uprightCrop(width: width, height: height, rollDegrees: rollDegrees)
        guard crop.width >= 1, crop.height >= 1 else { return nil }
        return StraightenPlan(rotationDegrees: -rollDegrees,
                              width: crop.width,
                              height: crop.height)
    }

    /// What happened to the horizon for one photo, and why.
    enum StraightenDecision: Equatable {
        /// Rotate by the plan, then crop to its upright frame.
        case rotate(StraightenPlan)
        /// The switch is off.
        case off
        /// Inside the noise floor; nothing to do.
        case alreadyLevel
        /// Tilted past the range where the crop keeps most of the picture.
        case pastRange

        var plan: StraightenPlan? {
            if case .rotate(let plan) = self { return plan }
            return nil
        }

        /// The words that go in the photo note. The engine and the tests call
        /// this one function, so the note cannot drift from the decision.
        func note(rollDegrees: Double) -> String {
            switch self {
            case .rotate:
                String(format: "straightened %.1f°", abs(rollDegrees))
            case .off:
                "not straightened, switch off"
            case .alreadyLevel:
                "already level"
            case .pastRange:
                "past \(Int(GeometryMath.maximumStraighten))°, left as shot"
            }
        }
    }

    /// One decision for the engine, the note and the tests.
    static func straightenDecision(rollDegrees: Double, width: Int, height: Int,
                                   enabled: Bool = true) -> StraightenDecision {
        guard enabled else { return .off }
        guard rollDegrees.isFinite, width > 0, height > 0 else { return .alreadyLevel }
        let magnitude = abs(rollDegrees)
        if magnitude < minimumStraighten { return .alreadyLevel }
        if magnitude > maximumStraighten { return .pastRange }
        guard let plan = straightenPlan(rollDegrees: rollDegrees, width: width, height: height, enabled: true) else {
            return .alreadyLevel
        }
        return .rotate(plan)
    }
}
