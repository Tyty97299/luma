import Foundation

/// Cinema-style exposure tools drawn over the viewfinder.
enum CinemaOverlay: String, CaseIterable, Identifiable, Codable, Sendable {
    case off
    case peaking
    case zebras
    case falseColour

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Off"
        case .peaking: "Focus peaking"
        case .zebras: "Zebras"
        case .falseColour: "False colour"
        }
    }

    var shortTitle: String {
        switch self {
        case .off: "Off"
        case .peaking: "Peak"
        case .zebras: "Zebra"
        case .falseColour: "False"
        }
    }

    var symbol: String {
        switch self {
        case .off: "eye.slash"
        case .peaking: "scope"
        case .zebras: "square.righthalf.filled"
        case .falseColour: "paintpalette"
        }
    }

    var blurb: String {
        switch self {
        case .off: "No overlay. The saved photo is never changed by these tools."
        case .peaking: "Red marks the sharpest edges, so you can see what is in focus."
        case .zebras: "Stripes mark pixels at or near clipping, before you press."
        case .falseColour: "Luminance becomes a colour ramp: blue is dark, red is clipped."
        }
    }
}
