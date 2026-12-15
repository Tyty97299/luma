import SwiftUI
import UIKit

/// Timelapse and interval shooting with the same engine as a single photo.
struct IntervalometerView: View {
    @ObservedObject var camera: CameraController
    @ObservedObject var library: ShotLibrary
    @ObservedObject var settings: LumaSettings
    @ObservedObject var calibration: CalibrationStore
    @ObservedObject var tuning: LensTuningStore

    @Environment(\.dismiss) private var dismiss
    @State private var interval: Double = 3
    @State private var count = 10
    @State private var isRunning = false
    @State private var completed = 0
    @State private var message: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Space.gutter) {
                    Panel("Interval") {
                        VStack(alignment: .leading, spacing: Theme.Space.small) {
                            HStack {
                                Text("Seconds between frames")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.textSecondary)
                                Spacer()
                                Text(String(format: "%.0f s", interval))
                                    .font(Theme.TypeScale.figure(.subheadline))
                                    .foregroundStyle(Theme.textPrimary)
                            }
                            Slider(value: $interval, in: 1...30, step: 1)
                                .tint(Theme.accent)
                            HStack {
                                Text("Frames")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.textSecondary)
                                Spacer()
                                Stepper("\(count)", value: $count, in: 2...120)
                                    .font(Theme.TypeScale.figure(.subheadline))
                            }
                            Text("About \(Int(Double(count) * interval)) s in total. Every frame is developed by the Luma engine and saved to the library.")
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Panel("Run") {
                        VStack(alignment: .leading, spacing: Theme.Space.small) {
                            HStack {
                                Text(isRunning ? "Frame \(min(completed + 1, count)) of \(count)" : "Ready")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Text("\(completed)")
                                    .font(Theme.TypeScale.figure(.subheadline))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            ProgressView(value: Double(completed), total: Double(max(count, 1)))
                                .tint(Theme.accent)
                            if let message {
                                Text(message)
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            HStack(spacing: Theme.Space.small) {
                                Button {
                                    Haptics.tap()
                                    if isRunning {
                                        stop()
                                    } else {
                                        start()
                                    }
                                } label: {
                                    Label(isRunning ? "Stop" : "Start", systemImage: isRunning ? "stop.fill" : "play.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(isRunning ? Theme.warning : Theme.accent)
                            }
                            Text("Keep the phone still. A tripod is best. The screen stays on while the run is active.")
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }
                }
                .padding(Theme.Space.screen)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Timelapse")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { stop(); dismiss() }
                }
            }
            .onDisappear { stop() }
        }
    }

    private func start() {
        guard isRunning == false else { return }
        isRunning = true
        completed = 0
        message = nil
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task { @MainActor in
            for index in 0..<count {
                if Task.isCancelled { break }
                do {
                    let bundle = try await camera.captureIntervalFrame()
                    _ = try await ShotPipeline.developAndSave(bundle: bundle,
                                                              settings: settings,
                                                              camera: camera,
                                                              library: library,
                                                              calibration: calibration,
                                                              tuning: tuning) { _, _ in }
                    completed = index + 1
                    Haptics.tap()
                } catch {
                    message = error.localizedDescription
                    break
                }
                if index < count - 1 {
                    try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                }
            }
            isRunning = false
            UIApplication.shared.isIdleTimerDisabled = false
            if completed > 0 {
                Haptics.success()
                message = "Saved \(completed) frame\(completed == 1 ? "" : "s")."
            }
        }
    }

    private func stop() {
        task?.cancel()
        task = nil
        isRunning = false
        UIApplication.shared.isIdleTimerDisabled = false
    }
}
