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
    @State private var showAdvanced = false
    @State private var showDetails = false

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
                    outputPanel
                    cameraPanel
                    toolsPanel
                    permissionPanel
                    advancedPanel
                    detailsPanel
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
            .onChange(of: camera.capabilities.hasRaw) { _, hasRaw in
                if hasRaw == false { settings.outputFormat = .heif }
            }
        }
    }

    // MARK: - Everyday panels

    private var lookPanel: some View {
        Panel("Look") {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                GlassSegmented(items: Look.allCases, title: { $0.title }, selection: $settings.look)
                Text(settings.look.blurb)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Applied after the engine finishes. You can use it again later on a kept RAW.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var outputPanel: some View {
        Panel("Output") {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                if camera.capabilities.hasRaw {
                    GlassSegmented(items: OutputFormat.allCases, title: { $0.shortTitle }, selection: $settings.outputFormat)
                    Text(settings.outputFormat.blurb)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    InfoRow(title: "File format", value: "HEIF", detail: "Ready to share")
                    Text("This iPhone does not offer RAW capture to Luma. Luma saves its finished 10-bit Display P3 HEIF.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                InfoRow(title: "Largest frame from this lens",
                        value: camera.maxDimensions.width > 0
                            ? "\(camera.maxDimensions.width) x \(camera.maxDimensions.height)"
                            : "—",
                        detail: camera.capabilities.hasRaw ? "RAW frame" : "Processed frame")
                InfoRow(title: "Colour", value: "Display P3", detail: "10-bit output")
            }
        }
    }

    private var cameraPanel: some View {
        Panel("Camera screen") {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                Toggle("Grid", isOn: $settings.grid)
                    .font(.subheadline)
                    .tint(Theme.accent)
                Toggle("Level", isOn: $settings.level)
                    .font(.subheadline)
                    .tint(Theme.accent)
                Toggle("Straighten automatically", isOn: $settings.straightenHorizon)
                    .font(.subheadline)
                    .tint(Theme.accent)
                Text("Level and straighten use the gyro. Straighten corrects tilts from 0.2° to 8° and crops to a level frame.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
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
            }
        }
    }

    private var toolsPanel: some View {
        Panel("Tools") {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                toolButton(title: "Open timelapse", systemImage: "timelapse") {
                    activeSheet = .intervalometer
                }
                toolButton(title: "Open calibration", systemImage: "circle.lefthalf.filled") {
                    activeSheet = .calibration
                }
                toolButton(title: "Open Compare", systemImage: "rectangle.split.2x1") {
                    activeSheet = .compare
                }
                Text("Timelapse shoots a frame at a set interval. Calibration removes sensor bias and lens vignetting. Compare measures a Luma photo against one from the iPhone Camera on the same pixels.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func toolButton(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
        }
        .buttonStyle(.bordered)
        .tint(Theme.accent)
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

    // MARK: - Collapsed panels

    private var advancedPanel: some View {
        Panel("Advanced") {
            DisclosureGroup(isExpanded: $showAdvanced) {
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

                    Divider().background(Theme.hairline)
                    Toggle("Best shot (3 frames)", isOn: $settings.bestShot)
                        .font(.subheadline)
                        .tint(Theme.accent)
                    Text("Takes three stills in Photo mode and keeps the sharpest.")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                    Toggle("Keep RAW to develop again", isOn: $settings.keepRawForReDevelop)
                        .font(.subheadline)
                        .tint(Theme.accent)
                    Toggle("Live histogram", isOn: $settings.showHistogram)
                        .font(.subheadline)
                        .tint(Theme.accent)
                    Toggle("Measure every stage", isOn: $settings.measureEngine)
                        .font(.subheadline)
                        .tint(Theme.accent)
                    Text("Records per-stage time, peak memory and thermal state in the photo details and Compare. Off by default.")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, Theme.Space.small)
            } label: {
                Text("Photo engine and developer tools")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
            }
            .tint(Theme.accent)
        }
    }

    private var detailsPanel: some View {
        Panel("Device & limits") {
            DisclosureGroup(isExpanded: $showDetails) {
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    capabilityList
                    Divider().background(Theme.hairline)
                    limitsList
                }
                .padding(.top, Theme.Space.small)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("What this iPhone can do")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Measured capabilities, engine timings and real limits")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .tint(Theme.accent)
        }
    }

    private var capabilityList: some View {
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

    private var limitsList: some View {
        VStack(alignment: .leading, spacing: Theme.Space.tight) {
            limit("ProRAW is Apple's own format and is not available to third-party apps. Luma captures Bayer DNG where the iPhone offers it.")
            limit("48 MP stills are Apple's processed path. Luma's RAW path is the sensor's Bayer frame, which is usually 12 MP on a 48 MP iPhone.")
            limit("The own demosaic runs on uncompressed DNG. If this iPhone writes a compressed DNG, Luma uses the system decoder with every Apple adjustment at zero, and the photo details say so.")
            limit("A preview frame is 1080p. It is never stretched into a still.")
            limit("A phone cannot collect more light than the sensor gives. Apple is still ahead in the darkest scenes, where its own night mode combines longer, smarter captures.")
            limit("No upscaling, no invented detail, no face changes. Every number in this app is read from the device or the file.")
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
