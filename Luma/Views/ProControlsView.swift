import SwiftUI

/// The manual panel: ISO, shutter, focus, white balance and exposure bias.
/// Everything shown is read from the device. The panel is two columns on a
/// phone held upright and one row of sliders when the phone is sideways.
struct ProControlsView: View {
    @ObservedObject var camera: CameraController
    @Binding var overlay: CinemaOverlay
    var landscape: Bool = false

    @State private var isoPosition: Double = 0
    @State private var shutterPosition: Double = 0.5
    @State private var focusPosition: Double = 0.5
    @State private var kelvin: Double = 5200
    @State private var bias: Double = 0

    private var slowestShutter: Double { max(0.02, min(1.0, camera.capabilities.slowestShutter)) }
    private var fastestShutter: Double { 1.0 / 4000 }

    private var shutterSeconds: Double {
        let low = log(fastestShutter)
        let high = log(slowestShutter)
        return exp(low + (high - low) * min(max(shutterPosition, 0), 1))
    }

    private var isoActual: Double {
        let low = Double(max(camera.capabilities.minISO, 24))
        let high = Double(max(camera.capabilities.maxISO, 1600))
        return low * pow(high / low, min(max(isoPosition, 0), 1))
    }

    private var liveReading: String {
        guard camera.liveISO > 0, camera.liveShutter > 0 else { return "Live" }
        return "\(Int(camera.liveISO)) ISO · \(Format.shutter(camera.liveShutter))"
    }

    var body: some View {
        Group {
            if landscape {
                landscapeBody
            } else {
                portraitBody
            }
        }
        .padding(landscape ? 12 : Theme.Space.medium)
        .glassSurface(cornerRadius: Theme.Radius.card, overDark: true)
        .onAppear(perform: syncInitial)
        .onChange(of: camera.liveISO) { _, _ in syncAutoPositions() }
        .onChange(of: camera.liveShutter) { _, _ in syncAutoPositions() }
        .onChange(of: camera.selectedLensID) { _, _ in lensChanged() }
    }

    // MARK: - Layouts

    private var landscapeBody: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                proLabel
                manualChip(title: "Manual exposure", on: camera.useManualExposure, action: toggleManualExposure)
                    .disabled(camera.capabilities.supportsManualExposure == false)
                    .opacity(camera.capabilities.supportsManualExposure ? 1 : 0.45)
                manualChip(title: "Manual WB", on: camera.useManualWhiteBalance, action: toggleManualWhiteBalance)
                    .disabled(camera.capabilities.supportsManualWhiteBalance == false)
                    .opacity(camera.capabilities.supportsManualWhiteBalance ? 1 : 0.45)
                overlayMenu
                Spacer(minLength: 4)
                Text(liveReading)
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                autoButton
            }
            HStack(alignment: .top, spacing: 8) {
                exposureSlider
                isoSlider
                shutterSlider
                whiteBalanceSlider(title: "WB")
                focusSlider
            }
        }
    }

    private var portraitBody: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                proLabel
                Text(liveReading)
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
                Spacer(minLength: 4)
                autoButton
            }
            HStack(spacing: 8) {
                manualChip(title: "Manual exposure", on: camera.useManualExposure, action: toggleManualExposure)
                    .disabled(camera.capabilities.supportsManualExposure == false)
                    .opacity(camera.capabilities.supportsManualExposure ? 1 : 0.45)
                manualChip(title: "Manual WB", on: camera.useManualWhiteBalance, action: toggleManualWhiteBalance)
                    .disabled(camera.capabilities.supportsManualWhiteBalance == false)
                    .opacity(camera.capabilities.supportsManualWhiteBalance ? 1 : 0.45)
                Spacer(minLength: 0)
                overlayMenu
            }
            exposureSlider
            HStack(alignment: .top, spacing: 10) {
                isoSlider
                shutterSlider
            }
            HStack(alignment: .top, spacing: 10) {
                whiteBalanceSlider(title: "White balance")
                focusSlider
            }
        }
    }

    // MARK: - Controls

    private var proLabel: some View {
        Text("PRO")
            .font(.system(size: 10, weight: .bold))
            .tracking(0.8)
            .foregroundStyle(.white.opacity(0.7))
            .fixedSize()
    }

    private var autoButton: some View {
        Button {
            Haptics.tap()
            resetAll()
        } label: {
            Text("Auto")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 10)
                .frame(minWidth: 44, minHeight: 44)
                .background(Capsule().fill(.white.opacity(0.10)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reset all controls to auto")
        .accessibilityIdentifier("pro-reset")
    }

    private var overlayMenu: some View {
        Menu {
            ForEach(CinemaOverlay.allCases) { item in
                Button {
                    Haptics.select()
                    overlay = item
                    camera.setOverlay(item)
                } label: {
                    Label(item.title, systemImage: item.symbol)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: overlay.symbol)
                    .font(.system(size: 10, weight: .semibold))
                Text(overlay == .off ? "Overlay" : overlay.shortTitle)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(overlay == .off ? .white.opacity(0.78) : Theme.accent)
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(Capsule().fill(.white.opacity(0.08)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.7))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Cinema overlay, \(overlay.title)")
        .accessibilityIdentifier("pro-overlay")
    }

    private func manualChip(title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.select()
            action()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(on ? Theme.accent : .white.opacity(0.78))
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(Capsule().fill(.white.opacity(on ? 0.16 : 0.08)))
            .overlay(Capsule().strokeBorder(on ? Theme.accent.opacity(0.5) : .white.opacity(0.12), lineWidth: 0.7))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private var exposureSlider: some View {
        ProSlider(title: "Exposure",
                  value: String(format: "%+.1f EV", bias),
                  systemName: "sun.max",
                  range: -3...3,
                  position: $bias,
                  compact: landscape,
                  onEdit: { value in camera.applyExposureBias(Float(value)) },
                  onCommit: {})
    }

    private var isoSlider: some View {
        ProSlider(title: "ISO",
                  value: "\(Int(isoActual))",
                  systemName: "circle.lefthalf.filled",
                  range: 0...1,
                  position: $isoPosition,
                  compact: landscape,
                  onEdit: { _ in
                      guard camera.useManualExposure else { return }
                      camera.applyManualExposure(iso: Float(isoActual), seconds: shutterSeconds)
                  },
                  onCommit: {})
            .disabled(camera.useManualExposure == false || camera.capabilities.supportsManualExposure == false)
            .opacity(camera.useManualExposure ? 1 : 0.45)
    }

    private var shutterSlider: some View {
        ProSlider(title: "Shutter",
                  value: Format.shutter(shutterSeconds),
                  systemName: "camera.metering.center.weighted",
                  range: 0...1,
                  position: $shutterPosition,
                  compact: landscape,
                  onEdit: { _ in
                      guard camera.useManualExposure else { return }
                      camera.applyManualExposure(iso: Float(isoActual), seconds: shutterSeconds)
                  },
                  onCommit: {})
            .disabled(camera.useManualExposure == false || camera.capabilities.supportsManualExposure == false)
            .opacity(camera.useManualExposure ? 1 : 0.45)
    }

    private func whiteBalanceSlider(title: String) -> some View {
        ProSlider(title: title,
                  value: "\(Int(kelvin)) K",
                  systemName: "thermometer.medium",
                  range: 2500...8500,
                  position: $kelvin,
                  compact: landscape,
                  onEdit: { value in
                      guard camera.useManualWhiteBalance else { return }
                      camera.applyWhiteBalance(kelvin: Int(value))
                  },
                  onCommit: {})
            .disabled(camera.useManualWhiteBalance == false || camera.capabilities.supportsManualWhiteBalance == false)
            .opacity(camera.useManualWhiteBalance ? 1 : 0.45)
    }

    private var focusSlider: some View {
        ProSlider(title: "Focus",
                  value: String(format: "%.2f", focusPosition),
                  systemName: "viewfinder",
                  range: 0...1,
                  position: $focusPosition,
                  compact: landscape,
                  onEdit: { value in camera.setFocusPosition(Float(value)) },
                  onCommit: {})
    }

    // MARK: - State

    private func syncInitial() {
        syncAutoPositions()
        kelvin = Double(camera.manualKelvin)
        bias = Double(camera.exposureBias)
    }

    private func lensChanged() {
        syncAutoPositions()
        kelvin = Double(camera.manualKelvin)
        bias = Double(camera.exposureBias)
        focusPosition = 0.5
    }

    private func syncAutoPositions() {
        guard camera.useManualExposure == false else { return }
        let low = Double(max(camera.capabilities.minISO, 24))
        let high = Double(max(camera.capabilities.maxISO, 1600))
        if camera.liveISO > 0 {
            let current = min(max(Double(camera.liveISO), low), high)
            isoPosition = high > low ? min(max(log(current / low) / log(high / low), 0), 1) : 0
        }
        if camera.liveShutter > 0 {
            let span = log(slowestShutter) - log(fastestShutter)
            if span > 0 {
                shutterPosition = min(max((log(camera.liveShutter) - log(fastestShutter)) / span, 0), 1)
            }
        }
    }

    private func toggleManualExposure() {
        guard camera.capabilities.supportsManualExposure else { return }
        let next = camera.useManualExposure == false
        camera.useManualExposure = next
        if next {
            camera.applyManualExposure(iso: Float(isoActual), seconds: shutterSeconds)
        } else {
            camera.restoreAutoExposure()
        }
    }

    private func toggleManualWhiteBalance() {
        guard camera.capabilities.supportsManualWhiteBalance else { return }
        let next = camera.useManualWhiteBalance == false
        camera.useManualWhiteBalance = next
        if next {
            camera.applyWhiteBalance(kelvin: Int(kelvin))
        } else {
            camera.setAutoWhiteBalance()
        }
    }

    private func resetAll() {
        camera.useManualExposure = false
        camera.restoreAutoExposure()
        camera.useManualWhiteBalance = false
        camera.setAutoWhiteBalance()
        camera.exposureBias = 0
        camera.applyExposureBias(0)
        camera.unlockFocus()
        bias = 0
        kelvin = 5200
        focusPosition = 0.5
        Haptics.success()
    }
}
