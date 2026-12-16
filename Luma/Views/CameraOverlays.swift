import SwiftUI

/// Thirds grid, drawn thin so it never competes with the scene.
struct GridOverlay: View {
    var body: some View {
        GeometryReader { proxy in
            Path { path in
                let width = proxy.size.width
                let height = proxy.size.height
                for index in 1...2 {
                    let x = width * CGFloat(index) / 3
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: height))
                    let y = height * CGFloat(index) / 3
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: width, y: y))
                }
            }
            .stroke(.white.opacity(0.22), lineWidth: 0.7)
        }
    }
}

/// The reticle that confirms a tap to focus.
struct FocusRing: View {
    @State private var scale: CGFloat = 1.35

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(Theme.accent, lineWidth: 1.6)
            .frame(width: 74, height: 74)
            .scaleEffect(scale)
            .shadow(color: .black.opacity(0.35), radius: 4)
            .onAppear {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.75)) { scale = 1 }
            }
            .accessibilityHidden(true)
    }
}

/// 64 bins, normalised.
struct LiveHistogram: View {
    var bins: [Float]
    var tint: Color = .white

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width / CGFloat(max(bins.count, 1))
            ZStack(alignment: .bottom) {
                ForEach(Array(bins.enumerated()), id: \.offset) { index, value in
                    let height = max(1, proxy.size.height * CGFloat(min(max(value, 0), 1)))
                    Rectangle()
                        .fill(tint.opacity(0.85))
                        .frame(width: max(width - 0.5, 0.5), height: height)
                        .offset(x: CGFloat(index) * width, y: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .clipped()
        }
    }
}

/// A compact manual control row used in the Pro panel.
struct ProSlider: View {
    var title: String
    var value: String
    var systemName: String
    var range: ClosedRange<Double>
    @Binding var position: Double
    var compact: Bool = false
    var onEdit: (Double) -> Void
    var onCommit: () -> Void

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: compact ? 4 : 6) {
                Image(systemName: systemName)
                    .font(.system(size: compact ? 9 : 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: compact ? 11 : 14)
                Text(title)
                    .font(.system(size: compact ? 9 : 10, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(compact ? 0.3 : 0.6)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 2)
                Text(value)
                    .font(.system(size: compact ? 10 : 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Slider(value: $position, in: range) { editing in
                if editing == false { onCommit() }
            }
            .tint(Theme.accent)
            .onChange(of: position) { _, new in onEdit(new) }
            .accessibilityLabel(title)
            .accessibilityValue(value)
        }
    }
}
