import Foundation

/// How a set of frames is merged.
enum MergeKind: String, Codable, Sendable {
    case single
    case fuse
    case mean
    case lighten
    case star
}

/// One frame in a capture set.
struct ExposureStep: Equatable, Sendable {
    var seconds: Double
    var iso: Float
    var bias: Float
    var automatic: Bool
}

/// A shooting mode. Each one states its frame count, its exposure ladder and how
/// long it will take, before it starts.
enum CaptureMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case photo
    case night
    case nightPortrait
    case astro
    case longExposure
    case brightNight

    /// The modes offered on the main camera screen. The other engine modes stay
    /// available to tests and future tools, while everyday use stays simple.
    static let featured: [CaptureMode] = [.photo, .night, .nightPortrait, .longExposure]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .photo: "Photo"
        case .night: "Night"
        case .nightPortrait: "Night Portrait"
        case .astro: "Astro"
        case .longExposure: "Long Exposure"
        case .brightNight: "Bright Night"
        }
    }

    var shortTitle: String {
        switch self {
        case .photo: "Photo"
        case .night: "Night"
        case .nightPortrait: "Portrait"
        case .astro: "Astro"
        case .longExposure: "Long"
        case .brightNight: "Bright"
        }
    }

    var symbol: String {
        switch self {
        case .photo: "camera"
        case .night: "moon.stars"
        case .nightPortrait: "person.crop.circle"
        case .astro: "sparkles"
        case .longExposure: "water.waves"
        case .brightNight: "sun.horizon"
        }
    }

    var blurb: String {
        switch self {
        case .photo: "One frame, the fastest path. Luma develops it itself."
        case .night: "Five short frames, aligned and averaged. Hold still."
        case .nightPortrait: "Five frames, then a face-aware tone map that keeps skin colour."
        case .astro: "Seven long frames on a tripod, with dark subtraction and star-safe denoise."
        case .longExposure: "Seven frames merged by the brightest sample: light trails, smooth water."
        case .brightNight: "Three frames at -2, 0 and +2 EV, fused: highlights kept, shadows lifted, sky dark."
        }
    }

    var frameCount: Int {
        switch self {
        case .photo: 1
        case .night: 5
        case .nightPortrait: 5
        case .astro: 7
        case .longExposure: 7
        case .brightNight: 3
        }
    }

    var merge: MergeKind {
        switch self {
        case .photo: .single
        case .night: .mean
        case .nightPortrait: .mean
        case .astro: .star
        case .longExposure: .lighten
        case .brightNight: .fuse
        }
    }

    var needsTripod: Bool {
        self == .astro || self == .longExposure
    }

    var usesFaces: Bool { self == .nightPortrait }

    /// The longest single exposure this mode will ask for, in seconds.
    var longestExposure: Double {
        switch self {
        case .photo: 0
        case .night: 0.4
        case .nightPortrait: 0.4
        case .astro: 2.0
        case .longExposure: 0.8
        case .brightNight: 0.2
        }
    }

    /// A stated duration, so the user knows what to expect before the press.
    /// Pass the frame count the phone will really use: a hot phone takes fewer.
    func estimatedSeconds(baseSeconds: Double, frames: Int? = nil) -> Double {
        let count = max(1, frames ?? frameCount)
        switch self {
        case .photo:
            return 0.4
        case .night:
            return 1.2 + Double(count) * max(0.12, min(baseSeconds * 2, 0.4))
        case .nightPortrait:
            return 1.4 + Double(count) * max(0.14, min(baseSeconds * 2, 0.4))
        case .astro:
            return 2.0 + Double(count) * (longestExposure + 0.35)
        case .longExposure:
            return 1.6 + Double(count) * (longestExposure + 0.25)
        case .brightNight:
            return 0.8 + Double(count) * 0.22
        }
    }

    func durationText(baseSeconds: Double, frames: Int? = nil) -> String {
        let seconds = estimatedSeconds(baseSeconds: baseSeconds, frames: frames)
        if seconds < 1 { return "under 1 s" }
        if seconds < 10 { return String(format: "about %.1f s", seconds) }
        return String(format: "about %.0f s", seconds)
    }

    /// The ladder, in the order the frames are shot.
    func steps(baseSeconds: Double, iso: Float, minSeconds: Double, maxSeconds: Double) -> [ExposureStep] {
        let base = max(minSeconds, min(baseSeconds, maxSeconds))
        let safeISO = max(1, iso)
        switch self {
        case .photo:
            return [ExposureStep(seconds: base, iso: safeISO, bias: 0, automatic: true)]
        case .night:
            let seconds = max(minSeconds, min(max(base * 6, 0.12), min(maxSeconds, 0.4)))
            return (0..<frameCount).map { _ in
                ExposureStep(seconds: seconds, iso: min(safeISO, 800), bias: 0, automatic: false)
            }
        case .nightPortrait:
            let seconds = max(minSeconds, min(max(base * 5, 0.10), min(maxSeconds, 0.4)))
            return (0..<frameCount).map { _ in
                ExposureStep(seconds: seconds, iso: min(safeISO, 640), bias: 0, automatic: false)
            }
        case .astro:
            let seconds = max(minSeconds, min(longestExposure, maxSeconds))
            return (0..<frameCount).map { _ in
                ExposureStep(seconds: seconds, iso: min(max(safeISO, 800), 3200), bias: 0, automatic: false)
            }
        case .longExposure:
            let seconds = max(minSeconds, min(longestExposure, maxSeconds))
            return (0..<frameCount).map { _ in
                ExposureStep(seconds: seconds, iso: min(safeISO, 400), bias: 0, automatic: false)
            }
        case .brightNight:
            // A real exposure bracket in shutter time: dark, base and bright
            // frames at -2, 0 and +2 EV. PhotoTuning.exposureGain then reads
            // 4, 1 and 0.25 from the recorded shutter and ISO.
            let iso = min(safeISO, 1600)
            let ceiling = min(maxSeconds, longestExposure)
            let low = max(minSeconds * 4, 0.0005)
            let high = max(low, ceiling / 4)
            let baseSeconds = max(low, min(max(base * 2, 0.0125), high))
            return [
                ExposureStep(seconds: max(minSeconds, baseSeconds / 4), iso: iso, bias: -2, automatic: false),
                ExposureStep(seconds: baseSeconds, iso: iso, bias: 0, automatic: false),
                ExposureStep(seconds: min(ceiling, baseSeconds * 4), iso: iso, bias: 2, automatic: false)
            ]
        }
    }
}
