import SwiftUI

/// Settings, the true device capability list, calibration, and the way into Compare.
struct SettingsView: View {
    @ObservedObject var settings: LumaSettings
    @ObservedObject var permissions: PermissionStore
    @ObservedObject var camera: CameraController
    @ObservedObject var library: ShotLibrary
    @ObservedObject var calibration: CalibrationStore
    @ObservedObject var tuning: LensTuningStore

    @Environment(\.dismiss) private var dismiss
    @State private var activeSheet: SettingsSheet?

    private enum SettingsSheet: String, Identifiable {
        case compare
        case calibration
        case intervalometer
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Space.gutter) {
                    lookPanel
                    enginePanel
                    outputPanel
                    capturePanel
                    calibrationPanel
                    timelapsePanel
                    capabilityPanel
                    permissionPanel
                    comparePanel
                    limitsPanel
                }
                .padding(Theme.Space.screen)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $activeSheet) { sheet in
                switch sheet {
                case .compare:
                    CompareView(library: library)
                case .calibration:
                    CalibrationView(calibration: calibration, camera: camera)
                case .intervalometer:
                    IntervalometerView(camera: camera,
                                       library: library,
                                       settings: settings,
                                       calibration: calibration,
                                       tuning: tuning)
                }
            }
        }
    }

    // MARK: - Panels

    private var lookPanel: some View {
        Panel("Look") {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                GlassSegmented(items: Look.allCases, title: { $0.title }, selection: $settings.look)
                Text(settings.look.blurb)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("A look is applied after the engine's tone, noise and detail work, so it never changes how much detail is kept. It can be re-applied later from the saved RAW.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var enginePanel: some View {
        Panel("Engine") {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                HStack {
                    Text("Denoise")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text(String(format: "%.0f%%", settings.denoise * 100))
                        .font(Theme.TypeScale.figure(.subheadline))
                        .foregroundStyle(Theme.textPrimary)
                }
                Slider(value: $settings.denoise, in: 0...1)
                    .tint(Theme.accent)
                    .disabled(settings.autoDenoise)
                    .opacity(settings.autoDenoise ? 0.5 : 1)
                Toggle("Scale by ISO automatically", isOn: $settings.autoDenoise)
                    .font(.subheadline)
                    .tint(Theme.accent)

                HStack {
                    Text("Detail")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text(String(format: "%.0f%%", settings.detail * 100))
                        .font(Theme.TypeScale.figure(.subheadline))
                        .foregroundStyle(Theme.textPrimary)
                }
                Slider(value: $settings.detail, in: 0...1)
                    .tint(Theme.accent)
                Text("Detail and noise pull against each other. The engine adds detail only where the edge mask says there is structure, and the halo guard stops overshoot.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider().background(Theme.hairline)
                Toggle("HDR exposure fusion", isOn: Binding(
                    get: { camera.capabilities.supportsHDRBracket && settings.hdrStack },
                    set: { settings.hdrStack = $0 }))
                    .font(.subheadline)
                    .tint(Theme.accent)
                    .disabled(camera.capabilities.supportsHDRBracket == false)
                Text(camera.capabilities.supportsHDRBracket
                     ? "Three frames at different exposures, aligned and fused on the GPU when the scene needs it."
                     : "This iPhone cannot set its own exposure duration, so no bracket is offered.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Night stack", isOn: Binding(
                    get: { camera.capabilities.supportsNightStack && settings.nightStack },
                    set: { settings.nightStack = $0 }))
                    .font(.subheadline)
                    .tint(Theme.accent)
                    .disabled(camera.capabilities.supportsNightStack == false)
                Text(camera.capabilities.supportsNightStack
                     ? "Five identical frames averaged to cut noise. Needs a steady hand."
                     : "This iPhone cannot hold a long exposure, so no night stack is offered.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Best shot (3 frames)", isOn: $settings.bestShot)
                    .font(.subheadline)
                    .tint(Theme.accent)
                Text("Takes three stills and keeps the sharpest, scored by Laplacian variance. Slower, but steadier for a still subject.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Keep RAW to develop again", isOn: $settings.keepRawForReDevelop)
                    .font(.subheadline)
                    .tint(Theme.accent)
                Divider().background(Theme.hairline)
                Toggle("Measure every stage", isOn: $settings.measureEngine)
                    .font(.subheadline)
                    .tint(Theme.accent)
                Text("When on, Luma times capture, align, merge, tone, denoise, detail and encode, samples peak memory, and records the thermal state at the start and the end. The numbers go into the photo, into metrics-log.json and into Compare. Off by default.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var outputPanel: some View {
        Panel("Output") {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                GlassSegmented(items: OutputFormat.allCases, title: { $0.shortTitle }, selection: $settings.outputFormat)
                Text(settings.outputFormat.blurb)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                InfoRow(title: "Largest frame from this lens",
                        value: camera.maxDimensions.width > 0
                            ? "\(camera.maxDimensions.width) x \(camera.maxDimensions.height)"
                            : "—",
                        detail: "Apple-processed path")
                InfoRow(title: "RAW offered",
                        value: camera.capabilities.hasRaw ? "Yes, Bayer DNG" : "No")
                InfoRow(title: "Working colour", value: "Display P3", detail: "10-bit output, no second compression")
                Text("Luma records the RAW frame itself. When the iPhone also offers a larger Apple-processed frame, Luma still develops the RAW and says so in the photo's details.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var capturePanel: some View {
        Panel("Camera screen") {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                Toggle("Grid", isOn: $settings.grid).font(.subheadline).tint(Theme.accent)
                Toggle("Level", isOn: $settings.level).font(.subheadline).tint(Theme.accent)
                Toggle("Straighten automatically", isOn: $settings.straightenHorizon)
                    .font(.subheadline)
                    .tint(Theme.accent)
                Text("Uses the gyro roll at the press. Corrects 0.2° to 8°, then crops to the largest upright frame: 1° costs 2.3% of the picture. Past 8° Luma only shows the reading. On by default.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Live histogram", isOn: $settings.showHistogram).font(.subheadline).tint(Theme.accent)
                HStack {
                    Text("Timer")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Picker("Timer", selection: $settings.timerSeconds) {
                        Text("Off").tag(0)
                        Text("3s").tag(3)
                        Text("10s").tag(10)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                }
                Text("The viewfinder keeps the last six preview frames in memory. They are used to reject a blurred still and to score a burst, never stretched into a photo.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var calibrationPanel: some View {
        Panel("Calibration") {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                Text(calibration.summary)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                Text("Dark frames remove the bias and fixed pattern noise of this sensor. A flat frame removes the real vignetting and colour shading of this lens. Both are shot here, on this phone.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Haptics.tap()
                    activeSheet = .calibration
                } label: {
                    Label("Open calibration", systemImage: "circle.lefthalf.filled")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
                .tint(Theme.accent)
            }
        }
    }

    private var timelapsePanel: some View {
        Panel("Timelapse") {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                Text("Shoot a frame every few seconds with the same engine. Each frame is developed and saved like a normal photo.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Haptics.tap()
                    activeSheet = .intervalometer
                } label: {
                    Label("Open timelapse", systemImage: "timelapse")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
                .tint(Theme.accent)
            }
        }
    }

    private var capabilityPanel: some View {
        Panel("What this iPhone can do") {
            VStack(spacing: 10) {
                ForEach(Array(camera.capabilities.lines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.tight) {
                        Image(systemName: line.2 ? "checkmark.circle.fill" : "minus.circle")
                            .font(.caption)
                            .foregroundStyle(line.2 ? Theme.success : Theme.textTertiary)
                        Text(line.0)
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Text(line.1)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .multilineTextAlignment(.trailing)
                    }
                }
                Text(camera.capabilities.resolutionSource)
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                Divider().background(Theme.hairline)
                InfoRow(title: "Demosaic", value: camera.capabilities.hasRaw ? "Luma on uncompressed DNG" : "System decoder",
                        detail: "a compressed DNG uses the system decoder, stated per photo")
                InfoRow(title: "Calibration", value: calibration.summary)
                InfoRow(title: "Thermal state", value: camera.budget.level.title,
                        detail: camera.budget.reason)
                InfoRow(title: "Shutter lag", value: camera.shutterLagMilliseconds.map { "\($0) ms" } ?? "—",
                        detail: "press to first frame")
                InfoRow(title: "Buffered frame at press", value: camera.prePressAgeMilliseconds.map { "\($0) ms old" } ?? "—",
                        detail: "the moment before the press")
                InfoRow(title: "Preview buffer", value: "\(camera.ringBuffer.count) frames",
                        detail: "\(camera.ringBuffer.storedBytes / 1024) KB")
                InfoRow(title: "Lens tuning", value: "\(tuning.tunings.count) lens profile\(tuning.tunings.count == 1 ? "" : "s")")
                if let metrics = library.shots.first?.metrics {
                    InfoRow(title: "Last measured run",
                            value: "\(metrics.totalMilliseconds) ms · peak \(metrics.peakMegabytes) MB",
                            detail: metrics.stageText)
                }
            }
        }
    }

    private var permissionPanel: some View {
        Panel("Permissions") {
            VStack(spacing: Theme.Space.small) {
                permissionRow(title: "Camera", status: permissions.cameraLabel, granted: permissions.cameraAllowed) {
                    Task { _ = await permissions.askCamera() }
                }
                permissionRow(title: "Photos", status: permissions.photosLabel, granted: permissions.photosAllowed) {
                    Task { _ = await permissions.askPhotos() }
                }
                Text("A denied permission cannot ask again. Use Open Settings to change it.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func permissionRow(title: String, status: String, granted: Bool, ask: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(granted ? Theme.success : Theme.warning)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(Theme.textPrimary)
            Spacer()
            Text(status)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
            if granted == false {
                Button(status == "Not asked yet" ? "Allow" : "Open Settings") {
                    Haptics.tap()
                    if status == "Not asked yet" { ask() } else { permissions.openSettings() }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .tint(Theme.accent)
            }
        }
    }

    private var comparePanel: some View {
        Panel("Compare with the iPhone Camera") {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                Text("Shoot the same scene in Luma and in the Camera app, then load both here. You get a split slider and real measurements on the same pixels. Save a result to build a tuning log.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Haptics.tap()
                    activeSheet = .compare
                } label: {
                    Label("Open Compare", systemImage: "rectangle.split.2x1")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.lumaPrimary)
            }
        }
    }

    private var limitsPanel: some View {
        Panel("Real limits") {
            VStack(alignment: .leading, spacing: Theme.Space.tight) {
                limit("ProRAW is Apple's own format and is not available to third-party apps. Luma captures Bayer DNG where the iPhone offers it.")
                limit("48 MP stills are Apple's processed path. Luma's RAW path is the sensor's Bayer frame, which is usually 12 MP on a 48 MP iPhone.")
                limit("The own demosaic runs on uncompressed DNG. If this iPhone writes a compressed DNG, Luma uses the system decoder with every Apple adjustment at zero, and the photo's details say so.")
                limit("A preview frame is 1080p. It is never stretched into a still: that would be invented detail.")
                limit("A phone cannot collect more light than the sensor gives. Luma wins on fine detail, high-contrast scenes and control. Apple is still ahead in the darkest scenes, where its own night mode combines longer, smarter captures.")
                limit("No upscaling, no invented detail, no face changes. Every number in this app is read from the device or the file.")
            }
        }
    }

    private func limit(_ text: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.tight) {
            Text("·")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Theme.accent)
            Text(text)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
