import SwiftUI

/// The manual panel: ISO, shutter, focus, white balance and exposure bias,
/// with the live histogram above them. Everything shown is read from the device.
struct ProControlsView: View {
    @ObservedObject var settings: LumaSettings
    @ObservedObject var camera: CameraController

    @State private var isoPosition: Double = 0
    @State private var shutterPosition: Double = 0.5
    @State private var focusPosition: Double = 0.5
    @State private var kelvin: Double = 5200
    @State private var bias: Double = 0
    @State private var didPrime = false

    private var slowestShutter: Double { max(0.02, min(1.0, camera.capabilities.slowestShutter)) }
    private var fastestShutter: Double { 1.0 / 4000 }

    private var shutterSeconds: Double {
        let low = log(fastestShutter)
        let high = log(slowestShutter)
        return exp(low + (high - low) * min(max(shutterPosition, 0), 1))
    }

    var body: some View {
        VStack(spacing: Theme.Space.small) {
            HStack {
                Label("Pro", systemImage: "dial.medium")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(.white.opacity(0.7))
                Spacer()
                Text("\(Int(camera.liveISO)) ISO · \(Format.shutter(camera.liveShutter))")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.65))
                Button {
                    Haptics.tap()
                    resetAll()
                } label: {
                    Text("Auto")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(.white.opacity(0.10)))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reset all controls to auto")
            }

            if settings.showHistogram {
                LiveHistogram(bins: camera.histogram.isEmpty ? [Float](repeating: 0, count: 64) : camera.histogram)
                    .frame(height: 34)
                    .padding(.horizontal, 2)
                    .accessibilityLabel("Live histogram")
            }

            Toggle(isOn: Binding(get: { camera.useManualExposure }, set: { value in
                camera.useManualExposure = value
                Haptics.select()
                if value {
                    camera.applyManualExposure(iso: Float(isoActual), seconds: shutterSeconds)
                } else {
                    camera.restoreAutoExposure()
                }
            })) {
                Text("Manual ISO and shutter")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .tint(Theme.accent)
            .disabled(camera.capabilities.supportsManualExposure == false)

            ProSlider(title: "ISO",
                      value: "\(Int(isoActual))",
                      systemName: "circle.lefthalf.filled",
                      range: 0...1,
                      position: $isoPosition,
                      onEdit: { _ in
                          guard camera.useManualExposure else { return }
                          camera.applyManualExposure(iso: Float(isoActual), seconds: shutterSeconds)
                      },
                      onCommit: {})

            ProSlider(title: "Shutter",
                      value: Format.shutter(shutterSeconds),
                      systemName: "camera.metering.center.weighted",
                      range: 0...1,
                      position: $shutterPosition,
                      onEdit: { _ in
                          guard camera.useManualExposure else { return }
                          camera.applyManualExposure(iso: Float(isoActual), seconds: shutterSeconds)
                      },
                      onCommit: {})

            ProSlider(title: "Focus",
                      value: String(format: "%.2f", focusPosition),
                      systemName: "viewfinder",
                      range: 0...1,
                      position: $focusPosition,
                      onEdit: { value in camera.setFocusPosition(Float(value)) },
                      onCommit: {})

            Toggle(isOn: Binding(get: { camera.useManualWhiteBalance }, set: { value in
                camera.useManualWhiteBalance = value
                Haptics.select()
                if value {
                    camera.applyWhiteBalance(kelvin: Int(kelvin))
                } else {
                    camera.setAutoWhiteBalance()
                }
            })) {
                Text("Manual white balance")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .tint(Theme.accent)
            .disabled(camera.capabilities.supportsManualWhiteBalance == false)

            ProSlider(title: "White balance",
                      value: "\(Int(kelvin)) K",
                      systemName: "thermometer.medium",
                      range: 2500...8500,
                      position: $kelvin,
                      onEdit: { value in
                          guard camera.useManualWhiteBalance else { return }
                          camera.applyWhiteBalance(kelvin: Int(value))
                      },
                      onCommit: {})

            ProSlider(title: "Exposure",
                      value: String(format: "%+.1f EV", bias),
                      systemName: "sun.max",
                      range: -3...3,
                      position: $bias,
                      onEdit: { value in camera.applyExposureBias(Float(value)) },
                      onCommit: {})
        }
        .padding(Theme.Space.medium)
        .glassSurface(cornerRadius: Theme.Radius.card, overDark: true)
        .onAppear(perform: prime)
    }

    private var isoActual: Double {
        let low = Double(max(camera.capabilities.minISO, 24))
        let high = Double(max(camera.capabilities.maxISO, 1600))
        return low * pow(high / low, min(max(isoPosition, 0), 1))
    }

    private func prime() {
        guard didPrime == false else { return }
        didPrime = true
        let low = Double(max(camera.capabilities.minISO, 24))
        let high = Double(max(camera.capabilities.maxISO, 1600))
        let current = Double(max(camera.liveISO, Float(low)))
        if high > low {
            isoPosition = min(max(log(current / low) / log(high / low), 0), 1)
        }
        shutterPosition = camera.liveShutter > 0
            ? min(max((log(camera.liveShutter) - log(fastestShutter)) / (log(slowestShutter) - log(fastestShutter)), 0), 1)
            : 0.5
        kelvin = Double(camera.manualKelvin)
        bias = Double(camera.exposureBias)
    }

    private func resetAll() {
        camera.useManualExposure = false
        camera.useManualWhiteBalance = false
        camera.restoreAutoExposure()
        camera.setAutoWhiteBalance()
        camera.exposureBias = 0
        camera.applyExposureBias(0)
        camera.unlockFocus()
        bias = 0
        Haptics.success()
    }
}
