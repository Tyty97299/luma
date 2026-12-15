import Combine
import Foundation

/// The five looks. A look is a small, fixed set of tone and colour moves applied
/// at the end of the engine, so every look keeps the same detail and noise work.
enum Look: String, CaseIterable, Identifiable, Codable, Sendable {
    case standard
    case vivid
    case natural
    case warm
    case mono

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: "Standard"
        case .vivid: "Vivid"
        case .natural: "Natural"
        case .warm: "Warm"
        case .mono: "Mono"
        }
    }

    var blurb: String {
        switch self {
        case .standard: "Balanced colour, full detail, gentle contrast. The default."
        case .vivid: "More saturation and punch, for sharing straight away."
        case .natural: "Flat and low contrast, with room to grade later."
        case .warm: "A little amber in the highlights and shadows."
        case .mono: "A neutral black and white with deep, clean shadows."
        }
    }

    var saturation: Double {
        switch self {
        case .standard: 1.06
        case .vivid: 1.22
        case .natural: 0.94
        case .warm: 1.04
        case .mono: 0.0
        }
    }

    var contrast: Double {
        switch self {
        case .standard: 1.0
        case .vivid: 1.12
        case .natural: 0.9
        case .warm: 1.02
        case .mono: 1.08
        }
    }

    /// Kelvin offset applied by the look. Positive is warmer.
    var warmth: Double {
        switch self {
        case .warm: 520
        default: 0
        }
    }

    var isMonochrome: Bool { self == .mono }
}

/// What the engine writes out.
enum OutputFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case heif
    case raw
    case rawPlusHeif

    var id: String { rawValue }

    var title: String {
        switch self {
        case .heif: "HEIF"
        case .raw: "DNG only"
        case .rawPlusHeif: "DNG + HEIF"
        }
    }

    var shortTitle: String {
        switch self {
        case .heif: "HEIF"
        case .raw: "RAW"
        case .rawPlusHeif: "RAW+"
        }
    }

    var blurb: String {
        switch self {
        case .heif: "Luma's finished photo, 10-bit Display P3. Small file, ready to share."
        case .raw: "The untouched sensor file. No Luma processing. Edit it on a computer."
        case .rawPlusHeif: "Both files: the DNG to edit later, and Luma's finished HEIF to keep."
        }
    }
}

/// Everything the engine and the camera screen need to remember between launches.
final class LumaSettings: ObservableObject {
    @Published var look: Look { didSet { save() } }
    /// 0 = off, 1 = strong. The engine scales this by ISO as well.
    @Published var denoise: Double { didSet { save() } }
    /// 0 = keep the grain, 1 = maximum detail. The engine scales the detail stage.
    @Published var detail: Double { didSet { save() } }
    @Published var autoDenoise: Bool { didSet { save() } }
    /// Shoot three stills and keep the sharpest. Off by default.
    @Published var bestShot: Bool { didSet { save() } }
    @Published var hdrStack: Bool { didSet { save() } }
    @Published var nightStack: Bool { didSet { save() } }
    @Published var outputFormat: OutputFormat { didSet { save() } }
    @Published var maxResolution: Bool { didSet { save() } }
    @Published var grid: Bool { didSet { save() } }
    @Published var level: Bool { didSet { save() } }
    @Published var mirrorFront: Bool { didSet { save() } }
    @Published var timerSeconds: Int { didSet { save() } }
    @Published var showHistogram: Bool { didSet { save() } }
    @Published var keepRawForReDevelop: Bool { didSet { save() } }
    /// Timings, peak memory and thermal state per shot. Off by default.
    @Published var measureEngine: Bool { didSet { save() } }
    /// Turn the photo back to level from the gyro roll. On by default.
    @Published var straightenHorizon: Bool { didSet { save() } }

    private static let key = "luma.settings.v1"

    private struct Stored: Codable {
        var look: String
        var denoise: Double
        var detail: Double?
        var autoDenoise: Bool
        var bestShot: Bool?
        var hdrStack: Bool
        var nightStack: Bool
        var outputFormat: String
        var maxResolution: Bool
        var grid: Bool
        var level: Bool
        var mirrorFront: Bool?
        var timerSeconds: Int
        var showHistogram: Bool
        var keepRawForReDevelop: Bool
        var measureEngine: Bool?
        var straightenHorizon: Bool?
    }

    init() {
        look = .standard
        denoise = 0.45
        detail = 0.5
        autoDenoise = true
        bestShot = false
        hdrStack = true
        nightStack = true
        outputFormat = .heif
        maxResolution = true
        grid = false
        level = true
        mirrorFront = true
        timerSeconds = 0
        showHistogram = true
        keepRawForReDevelop = true
        measureEngine = false
        straightenHorizon = true

        guard let data = UserDefaults.standard.data(forKey: LumaSettings.key),
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return }
        look = Look(rawValue: stored.look) ?? .standard
        denoise = stored.denoise
        detail = stored.detail ?? 0.5
        autoDenoise = stored.autoDenoise
        bestShot = stored.bestShot ?? false
        hdrStack = stored.hdrStack
        nightStack = stored.nightStack
        outputFormat = OutputFormat(rawValue: stored.outputFormat) ?? .heif
        maxResolution = stored.maxResolution
        grid = stored.grid
        level = stored.level
        mirrorFront = stored.mirrorFront ?? true
        timerSeconds = stored.timerSeconds
        showHistogram = stored.showHistogram
        keepRawForReDevelop = stored.keepRawForReDevelop
        measureEngine = stored.measureEngine ?? false
        straightenHorizon = stored.straightenHorizon ?? true
    }

    /// The denoise strength handed to the engine, after the auto rule.
    /// Auto is gentler in bright light, stronger in shadow, and never above 0.85.
    func effectiveDenoise(iso: Float) -> Double {
        guard autoDenoise else { return min(max(denoise, 0), 1) }
        let isoFactor = min(max((Double(iso) - 80) / 3000, 0), 1)
        let base = 0.18 + 0.55 * isoFactor
        return min(max(base * (0.6 + 0.8 * denoise), 0), 0.9)
    }

    private func save() {
        let stored = Stored(look: look.rawValue,
                            denoise: denoise,
                            detail: detail,
                            autoDenoise: autoDenoise,
                            bestShot: bestShot,
                            hdrStack: hdrStack,
                            nightStack: nightStack,
                            outputFormat: outputFormat.rawValue,
                            maxResolution: maxResolution,
                            grid: grid,
                            level: level,
                            mirrorFront: mirrorFront,
                            timerSeconds: timerSeconds,
                            showHistogram: showHistogram,
                            keepRawForReDevelop: keepRawForReDevelop,
                            measureEngine: measureEngine,
                            straightenHorizon: straightenHorizon)
        guard let data = try? JSONEncoder().encode(stored) else { return }
        UserDefaults.standard.set(data, forKey: LumaSettings.key)
    }
}
