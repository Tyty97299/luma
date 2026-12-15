import SwiftUI
import UIKit

/// Every colour role in the app, in both palettes. Views use these names only.
enum Theme {
    // MARK: Canvas and surfaces

    static let background = Color(light: 0xF6F6F3, dark: 0x05070A)
    static let surface = Color(light: 0xFFFFFF, dark: 0x0E1116)

    // MARK: Text, three levels

    static let textPrimary = Color(light: 0x0B0E12, dark: 0xF4F6F9)
    static let textSecondary = Color(light: 0x4A5361, dark: 0xA9B3C1)
    static let textTertiary = Color(light: 0x79828F, dark: 0x7A8494)

    // MARK: Accent — warm light on a cold world

    static let accent = Color(light: 0xD9641E, dark: 0xFFA45C)
    static let accentDeep = Color(light: 0xB64A12, dark: 0xFF7A2F)
    static let accentSoft = Color(light: 0xFFE2CE, dark: 0x4A2A15)
    static let onAccent = Color(light: 0xFFFFFF, dark: 0x1A0D05)

    // MARK: Status

    static let warning = Color(light: 0xA85B00, dark: 0xFFB340)
    static let danger = Color(light: 0xBE2A3C, dark: 0xFF6B7A)
    static let success = Color(light: 0x0B7A5C, dark: 0x4CE3B8)

    // MARK: Glass

    static let glassEdgeTop = Color(light: 0xFFFFFF, lightAlpha: 0.95, dark: 0xFFFFFF, darkAlpha: 0.30)
    static let glassEdgeSoft = Color(light: 0x18140F, lightAlpha: 0.05, dark: 0xFFFFFF, darkAlpha: 0.04)
    static let glassFill = Color(light: 0xFFFFFF, lightAlpha: 0.62, dark: 0xFFFFFF, darkAlpha: 0.05)
    static let glassShadow = Color(light: 0x2A1D12, lightAlpha: 0.12, dark: 0x000000, darkAlpha: 0.55)

    // MARK: Dividers and chips

    static let hairline = Color(light: 0x0B0E12, lightAlpha: 0.10, dark: 0xFFFFFF, darkAlpha: 0.12)
    static let chipFill = Color(light: 0x0B0E12, lightAlpha: 0.06, dark: 0xFFFFFF, darkAlpha: 0.08)
    static let chipStroke = Color(light: 0xFFFFFF, lightAlpha: 0.9, dark: 0xFFFFFF, darkAlpha: 0.14)

    // MARK: Gradients

    static var primaryGradient: LinearGradient {
        LinearGradient(colors: [accentDeep, accent], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// The scrim behind chrome that floats over a bright viewfinder.
    static var chromeScrim: LinearGradient {
        LinearGradient(colors: [.black.opacity(0.55), .black.opacity(0.0)],
                       startPoint: .top, endPoint: .bottom)
    }
}

/// One spacing scale, one set of radii, one type scale. Every screen uses these.
extension Theme {
    enum Space {
        static let hair: CGFloat = 4
        static let tight: CGFloat = 8
        static let small: CGFloat = 12
        static let medium: CGFloat = 16
        static let large: CGFloat = 24
        static let huge: CGFloat = 32
        /// The screen margin and the card inset.
        static let screen: CGFloat = 20
        static let card: CGFloat = 20
        /// The space between two cards.
        static let gutter: CGFloat = 16
    }

    enum Radius {
        /// Cards, panels and sheets.
        static let card: CGFloat = 28
        /// Buttons, chips, fields and small controls.
        static let control: CGFloat = 22
    }

    enum TypeScale {
        static let display = Font.system(.largeTitle, design: .rounded, weight: .bold)
        static let title = Font.system(.title2, design: .rounded, weight: .bold)
        static let headline = Font.system(.headline, design: .rounded, weight: .semibold)
        static let body = Font.body
        static let caption = Font.caption
        static let label = Font.caption2.weight(.semibold)

        /// A figure with rounded digits, so columns line up.
        static func figure(_ style: Font.TextStyle = .title3) -> Font {
            .system(style, design: .rounded, weight: .semibold).monospacedDigit()
        }

        static func hero(_ size: CGFloat) -> Font {
            .system(size: size, weight: .bold, design: .rounded)
        }
    }
}

extension Color {
    init(light: UInt32, lightAlpha: Double = 1, dark: UInt32, darkAlpha: Double = 1) {
        self.init(uiColor: UIColor { traits in
            let dark_ = traits.userInterfaceStyle == .dark
            let hex = dark_ ? dark : light
            let alpha = dark_ ? darkAlpha : lightAlpha
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: CGFloat(alpha))
        })
    }

    /// A colour for UI drawn over the live viewfinder, which is always dark-ish.
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha)
    }
}

/// Deep glass, built for chrome that sits over a live camera image.
///
/// On iOS 26 this is real Liquid Glass. Below that it is an ultra-thin material
/// with one light tint, a top sheen and a hairline edge. Both keep white text
/// readable over a bright sky, because the dark scrim is part of the surface.
struct WorkspaceGlass: ViewModifier {
    var cornerRadius: CGFloat = Theme.Radius.control
    var tint: Color = .white
    var tintAmount: Double = 0.06
    var overDark: Bool = false

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            if #available(iOS 26.0, *), reduceTransparency == false, contrast != .increased {
                content.glassEffect(.regular.tint(tint.opacity(tintAmount)), in: shape)
            } else if reduceTransparency {
                content.background { shape.fill(overDark ? Color(hex: 0x14171C) : Theme.surface) }
            } else {
                content.background { fill(shape) }
            }
        }
        .overlay { edge(shape) }
        .clipShape(shape)
        .contentShape(shape)
    }

    private func fill(_ shape: RoundedRectangle) -> some View {
        ZStack {
            shape.fill(.ultraThinMaterial)
            shape.fill((overDark ? Color.black : tint).opacity(overDark ? 0.34 : 0.05))
            shape.fill(LinearGradient(colors: [Theme.glassFill, .clear],
                                      startPoint: .top, endPoint: .center))
        }
    }

    private func edge(_ shape: RoundedRectangle) -> some View {
        shape.strokeBorder(
            LinearGradient(colors: [Theme.glassEdgeTop, Theme.glassEdgeSoft, Theme.glassEdgeSoft],
                           startPoint: .top,
                           endPoint: .bottom),
            lineWidth: 0.8)
            .allowsHitTesting(false)
    }
}

extension View {
    /// The floating glass surface used by every bar, pill and panel.
    func glassSurface(cornerRadius: CGFloat = Theme.Radius.control,
                      tint: Color = .white,
                      tintAmount: Double = 0.06,
                      overDark: Bool = false) -> some View {
        modifier(WorkspaceGlass(cornerRadius: cornerRadius,
                                tint: tint,
                                tintAmount: tintAmount,
                                overDark: overDark))
    }

    /// Text drawn on glass over the viewfinder needs a shadow, not a lighter colour.
    func chromeText() -> some View {
        shadow(color: .black.opacity(0.45), radius: 2, x: 0, y: 1)
    }
}
