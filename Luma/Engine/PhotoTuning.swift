import Foundation

/// The engine's tuning numbers in one place.
///
/// Foundation only, so `swift test` builds it in `LumaMath` and the app target
/// compiles the same file. The engine and the picture bench both call these
/// functions, so a number in the bench report is the number the app runs.
enum PhotoTuning {
    // MARK: - Tone map

    /// One `luma_tonemap` call. The kernel buffers are in this order:
    /// 0 exposure, 1 contrast, 2 shadowLift, 3 whitePoint, 4 skyLift,
    /// 5 foliageLift, 6 skinProtect, 7 faceProtect.
    struct ToneMap: Equatable {
        var exposure: Float
        var contrast: Float
        var shadowLift: Float
        var whitePoint: Float
        var skyLift: Float
        var foliageLift: Float
        var skinProtect: Float
        var faceProtect: Float
    }

    /// The tone-map parameters for one shot: the look's contrast times the lens
    /// tuning contrast, the mode's shadow lift, and the skin and face
    /// protection. The picture bench calls this with the same arguments the
    /// engine uses.
    static func toneMap(look: Look,
                        mode: CaptureMode,
                        tuningContrast: Double,
                        skinProtect: Bool) -> ToneMap {
        let shadowLift: Float
        switch mode {
        case .brightNight: shadowLift = 0.95
        case .night, .nightPortrait, .astro: shadowLift = 0.55
        default: shadowLift = look == .natural ? 0.6 : 0.25
        }
        return ToneMap(exposure: 1,
                       contrast: Float(look.contrast * tuningContrast),
                       shadowLift: shadowLift,
                       whitePoint: 1,
                       skyLift: mode == .brightNight ? 0.7 : 0.45,
                       foliageLift: 0.3,
                       skinProtect: skinProtect ? 0.8 : 0,
                       faceProtect: mode == .nightPortrait ? 0.65 : 0)
    }

    // MARK: - Denoise

    /// One `luma_denoise` direction pass. The engine runs two passes, horizontal
    /// then vertical.
    struct Denoise: Equatable {
        var sigmaRange: Float
        var sigmaSpace: Float
        var radius: Int
    }

    /// The denoise parameters for one ISO and strength (already scaled by the
    /// lens tuning).
    static func denoise(iso: Float, strength: Double, readNoise: Float = 0) -> Denoise {
        let clamped = min(max(strength, 0), 1)
        return Denoise(sigmaRange: NoiseModel.sigmaRange(iso: iso, strength: clamped, readNoise: readNoise),
                       sigmaSpace: Float(1.2 + 3.0 * clamped),
                       radius: Int((1 + 2 * clamped).rounded()))
    }

    // MARK: - Detail

    /// One `luma_detail` call and the two blur sigmas of its layers. Kernel
    /// buffers: 0 amount, 1 micro, 2 edgeThreshold, 3 haloLimit, 4 overshoot.
    struct Detail: Equatable {
        var amount: Float
        var micro: Float
        var edgeThreshold: Float
        var haloLimit: Float
        /// Fraction of the local tonal range (high - low) by which the result
        /// may pass the pixel's own extreme: the bounded overshoot at a hard
        /// edge. 0 is the strict guard, which removes all detail at a 1 px step.
        var overshoot: Float
        /// The two Gaussian sigmas. They grow with the frame so the detail has
        /// the same size relative to the picture on any lens.
        var fineSigma: Double
        var coarseSigma: Double
    }

    /// The detail parameters for an amount (request detail times the lens
    /// tuning) and the frame size in pixels.
    static func detail(amount: Double, width: Int, height: Int) -> Detail {
        let clamped = min(max(amount, 0), 1)
        let unit = Double(max(width, height)) / 4000
        return Detail(amount: Float(0.35 + 0.55 * clamped),
                      micro: Float(0.18 + 0.12 * clamped),
                      edgeThreshold: 0.012,
                      haloLimit: 1.6,
                      overshoot: 0.02,
                      fineSigma: max(0.8, 1.2 * unit),
                      coarseSigma: max(3.0, 6.0 * unit))
    }

    // MARK: - Demosaic

    /// One `luma_demosaic` call. Kernel buffer 6 is
    /// (greenGradient, edgeDirected, clampGreen, 0).
    struct Demosaic: Equatable {
        /// Weight of the Hamilton-Adams gradient correction in green at a red
        /// or blue site. 0 is bilinear green; 1 is the full correction.
        var greenGradient: Float
        /// 0 averages the horizontal and vertical estimates; 1 picks the
        /// direction with the smaller gradient (edge-directed).
        var edgeDirected: Float
        /// 1 clamps the interpolated green to the range of its four raw
        /// neighbours; 0 leaves it free.
        var clampGreen: Float
    }

    static func demosaic() -> Demosaic {
        Demosaic(greenGradient: 1, edgeDirected: 1, clampGreen: 1)
    }

    // MARK: - Bracket merge (fuse and lighten)

    /// Shared bracket tuning for `luma_fuse` and `luma_lighten`.
    struct Bracket: Equatable {
        /// Raw frame luma (0...1) where the shadow weight reaches 1. Below it
        /// the weight falls as (luma / shadowHigh)^shadowPower, so the
        /// brightest unclipped frame carries the shadows.
        var shadowHigh: Float
        var shadowPower: Float
        /// Raw max channel where a frame starts to count as clipped (0.92)
        /// and where it gets no weight at all (0.995). `luma_lighten` skips
        /// frames above `highlightHigh`.
        var highlightLow: Float
        var highlightHigh: Float
    }

    static func bracket() -> Bracket {
        Bracket(shadowHigh: 0.08, shadowPower: 3, highlightLow: 0.92, highlightHigh: 0.995)
    }

    /// Gain that puts a frame in the reference frame's exposure units from
    /// its shutter time and ISO. Same exposure (a mean or lighten stack) gives
    /// 1. Limited to 1/64...64 so bad metadata cannot explode.
    static func exposureGain(seconds: Double, iso: Float, referenceSeconds: Double, referenceISO: Float) -> Float {
        let frame = max(seconds * Double(max(iso, 1)), 1e-9)
        let reference = max(referenceSeconds * Double(max(referenceISO, 1)), 1e-9)
        return Float(min(max(reference / frame, 1.0 / 64.0), 64.0))
    }

    /// Skin protection after the look (`luma_skin` strength).
    static let skinStrength: Float = 0.85
}
