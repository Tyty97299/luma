import SwiftUI
import UIKit

// MARK: - Controls

/// A glass icon button. Always 44 points or more, always labelled.
struct GlassIconButton: View {
    var systemName: String
    var label: String
    var isOn: Bool = false
    var tint: Color = .white
    var size: CGFloat = 44
    var action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isOn ? Theme.onAccent : tint)
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background {
            Circle()
                .fill(isOn ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.ultraThinMaterial))
                .overlay(Circle().strokeBorder(.white.opacity(isOn ? 0.0 : 0.18), lineWidth: 0.7))
        }
        .buttonShadow()
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

/// The one primary action on a screen: an orange surface with dark text that
/// clears 4.5:1 in both palettes, a 22-point radius and a 44-point minimum.
struct LumaPrimaryButtonStyle: ButtonStyle {
    var tint: Color = Theme.accent
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color(hex: 0x1A0D05))
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                    .fill(tint)
                    .opacity(isEnabled ? 1 : 0.45)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.82), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == LumaPrimaryButtonStyle {
    static var lumaPrimary: LumaPrimaryButtonStyle { LumaPrimaryButtonStyle() }
    static func lumaPrimary(tint: Color) -> LumaPrimaryButtonStyle { LumaPrimaryButtonStyle(tint: tint) }
}

/// A reading with a caption, used in the top bar and in EXIF rows.
struct ReadoutChip: View {
    var value: String
    var caption: String
    var tint: Color = .white

    var body: some View {
        VStack(spacing: 1) {
            Text(value)
                .font(Theme.TypeScale.figure(.caption))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(caption)
                .font(.system(size: 8, weight: .semibold))
                .textCase(.uppercase)
                .tracking(0.8)
                .foregroundStyle(tint.opacity(0.62))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Capsule(style: .continuous).fill(.black.opacity(0.28)))
        .overlay(Capsule(style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(caption): \(value)")
    }
}

/// A segmented control that behaves like a glass pill rail.
struct GlassSegmented<Item: Hashable>: View {
    var items: [Item]
    var title: (Item) -> String
    @Binding var selection: Item

    @Namespace private var pill

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                let active = item == selection
                Button {
                    guard active == false else { return }
                    Haptics.select()
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        selection = item
                    }
                } label: {
                    Text(title(item))
                        .font(.system(size: 12, weight: active ? .bold : .medium))
                        .foregroundStyle(active ? Color(hex: 0x1A0D05) : Theme.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 6)
                        .frame(minHeight: 30)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background {
                    if active {
                        Capsule(style: .continuous)
                            .fill(.white)
                            .matchedGeometryEffect(id: "segment", in: pill)
                            .shadow(color: .black.opacity(0.10), radius: 3, y: 1)
                    }
                }
                .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(3)
        .background(Capsule(style: .continuous).fill(Theme.chipFill))
        .overlay(Capsule(style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.6))
    }
}

/// Label and value on one row, for settings and EXIF.
struct InfoRow: View {
    var title: String
    var value: String
    var detail: String?
    var tint: Color = Theme.textPrimary
    var valueIsLong = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.small) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.Space.tight)
            VStack(alignment: .trailing, spacing: 2) {
                Text(value)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(tint)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(valueIsLong ? 3 : 2)
                if let detail {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A card on a settings or detail screen.
struct Panel<Content: View>: View {
    var title: String?
    let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            if let title {
                Text(title)
                    .font(.caption2.weight(.bold))
                    .textCase(.uppercase)
                    .tracking(1.2)
                    .foregroundStyle(Theme.textTertiary)
            }
            content
        }
        .padding(Theme.Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Theme.surface)
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 0.7))
        }
    }
}

/// A 44-point slider row with a value readout, used by the Pro panel.
struct ControlSlider: View {
    var title: String
    var valueText: String
    var systemName: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var onChange: (Double) -> Void

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Label(title, systemImage: systemName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(valueText)
                    .font(Theme.TypeScale.figure(.caption))
                    .foregroundStyle(Theme.textPrimary)
                    .contentTransition(.numericText())
            }
            Slider(value: $value, in: range) { editing in
                if editing == false { onChange(value) }
            }
            .tint(Theme.accent)
            .onChange(of: value) { _, new in onChange(new) }
            .accessibilityLabel(title)
            .accessibilityValue(valueText)
        }
    }
}

// MARK: - Sharing

struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

// MARK: - Small helpers

extension View {
    func buttonShadow() -> some View {
        shadow(color: .black.opacity(0.28), radius: 10, x: 0, y: 4)
    }
}

enum Format {
    /// 1/125, 1.6s, 0.4"
    static func shutter(_ seconds: Double) -> String {
        guard seconds > 0, seconds.isFinite else { return "—" }
        if seconds >= 1 { return String(format: "%.1fs", seconds) }
        let denominator = Int((1 / seconds).rounded())
        return "1/\(denominator)"
    }

    static func pixels(_ width: Int, _ height: Int) -> String {
        "\(width) x \(height)"
    }

    static func megapixels(_ width: Int, _ height: Int) -> String {
        String(format: "%.1f MP", Double(width * height) / 1_000_000)
    }

    static func focal(_ value: Double) -> String {
        value > 0 ? String(format: "%.1f mm", value) : "—"
    }
}
