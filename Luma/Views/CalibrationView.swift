import CoreImage
import SwiftUI

/// Dark and flat frames, shot on this phone, for this sensor and these lenses.
struct CalibrationView: View {
    @ObservedObject var calibration: CalibrationStore
    @ObservedObject var camera: CameraController

    @Environment(\.dismiss) private var dismiss
    @State private var isWorking = false
    @State private var message: String?
    @State private var darkISO: Float = 800
    @State private var darkCount = 3

    private let context = CIContext(options: [.cacheIntermediates: false])
    private let isoChoices: [Float] = [200, 400, 800, 1600, 3200]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Space.gutter) {
                    intro
                    darkPanel
                    flatPanel
                    storedPanel
                }
                .padding(Theme.Space.screen)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Calibration")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var intro: some View {
        Panel("Why this helps") {
            Text("A dark frame records the bias and the fixed pattern noise of this sensor at one ISO. A flat frame records the real vignetting and colour shading of this lens. Luma subtracts the first and divides by the second, before denoise and tone mapping. Nothing is shipped as a guess: a profile exists only after you shoot it here.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var darkPanel: some View {
        Panel("Dark frames") {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                Text("Cover the lens completely with your hand or a cloth, in a dark room. Then capture three frames.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Text("ISO")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Picker("ISO", selection: $darkISO) {
                        ForEach(isoChoices, id: \.self) { value in
                            Text("\(Int(value))").tag(value)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }

                Button {
                    Task { await captureDark() }
                } label: {
                    Label(isWorking ? "Working" : "Capture dark frames", systemImage: "circle.lefthalf.filled")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(isWorking || camera.isCapturing)

                Text("The profile is stored for this ISO. Shoot one profile for each ISO you use at night.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private var flatPanel: some View {
        Panel("Flat field") {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                Text("Point the camera at a plain white wall or a sheet of paper that fills the frame, evenly lit. Capture one frame for the lens you are using now.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    Task { await captureFlat() }
                } label: {
                    Label(isWorking ? "Working" : "Capture flat field", systemImage: "square.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
                .tint(Theme.accent)
                .disabled(isWorking || camera.isCapturing)

                Text("Current lens: \(camera.lenses.first(where: { $0.id == camera.selectedLensID })?.chipTitle ?? "—")")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private var storedPanel: some View {
        Panel("Stored on this iPhone") {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                if calibration.darks.isEmpty, calibration.flats.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Space.tight) {
                        HStack(spacing: 8) {
                            Image(systemName: "circle.lefthalf.filled")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                            Text("No calibration files yet")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .accessibilityIdentifier("calibration-empty-title")
                        }
                        Text("Capture dark frames and a flat field above. They remove sensor bias and lens vignetting from your photos.")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                ForEach(calibration.darks) { dark in
                    InfoRow(title: "Dark · ISO \(Int(dark.iso))",
                            value: String(format: "noise %.1f", dark.readNoise),
                            detail: "\(dark.width) x \(dark.height) map")
                }
                ForEach(Array(calibration.flats.values).sorted(by: { $0.lensID < $1.lensID }), id: \.lensID) { flat in
                    InfoRow(title: "Flat · \(lensName(flat.lensID))",
                            value: String(format: "gain %.2f–%.2f", flat.gain.min() ?? 1, flat.gain.max() ?? 1),
                            detail: "\(flat.width) x \(flat.height) map")
                }
                if let message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                if calibration.darks.isEmpty == false || calibration.flats.isEmpty == false {
                    Button("Clear all calibration", role: .destructive) {
                        Haptics.tap()
                        calibration.removeAll()
                    }
                    .font(.caption.weight(.semibold))
                }
            }
        }
    }

    private func lensName(_ id: String) -> String {
        camera.lenses.first(where: { $0.id == id })?.chipTitle ?? "lens"
    }

    @MainActor
    private func captureDark() async {
        isWorking = true
        message = nil
        defer { isWorking = false }
        do {
            let urls = try await camera.captureCalibrationDark(iso: darkISO, count: darkCount)
            guard let profile = CalibrationBuilder.darkProfile(urls: urls,
                                                               iso: darkISO,
                                                               shutter: 1.0 / 30.0) else {
                message = "The dark frames could not be read. This iPhone may write a compressed DNG."
                return
            }
            calibration.add(dark: profile)
            message = "Dark profile saved for ISO \(Int(darkISO))."
            Haptics.success()
        } catch {
            message = error.localizedDescription
            Haptics.error()
        }
    }

    @MainActor
    private func captureFlat() async {
        isWorking = true
        message = nil
        defer { isWorking = false }
        do {
            let url = try await camera.captureCalibrationFlat()
            guard let profile = CalibrationBuilder.flatProfile(url: url,
                                                               lensID: camera.currentLensID,
                                                               context: context) else {
                message = "The flat frame could not be read."
                return
            }
            calibration.add(flat: profile)
            message = "Flat field saved for this lens."
            Haptics.success()
        } catch {
            message = error.localizedDescription
            Haptics.error()
        }
    }
}
