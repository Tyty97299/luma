import Foundation

/// The five looks. A look is a small, fixed set of tone and colour moves applied
/// at the end of the engine, so every look keeps the same detail and noise work.
///
/// Foundation only, so `swift test` builds it in `LumaMath`: the picture bench
/// asks `PhotoTuning` for the same tone-map parameters the app uses.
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
