import SwiftUI

/// Settings, the true device capability list, and the way into Compare.
struct SettingsView: View {
    @ObservedObject var settings: LumaSettings
    @ObservedObject var permissions: PermissionStore
    @ObservedObject var camera: CameraController
    @ObservedObject var library: ShotLibrary

    @Environment(\.dismiss) private var dismiss
    @State private var showCompare = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Space.gutter) {
                    lookPanel
                    enginePanel
                    outputPanel
                    capturePanel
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
            .sheet(isPresented: $showCompare) {
                CompareView(library: library)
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
                Text("A look is applied after the engine's tone, noise and detail work, so it never changes how much detail is kept.")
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
                Text("The engine widens the range threshold as ISO climbs, and lifts denoise in shadows. Detail is kept by an edge mask, so fine texture is not smeared.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Divider().background(Theme.hairline)
                Toggle("HDR exposure fusion", isOn: $settings.hdrStack)
                    .font(.subheadline)
                    .tint(Theme.accent)
                    .disabled(camera.capabilities.supportsHDRBracket == false)
                Text(camera.capabilities.supportsHDRBracket
                     ? "Three frames at different exposures, aligned and fused on the GPU when the scene needs it."
                     : "This iPhone cannot set its own exposure duration, so no bracket is offered.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Night stack", isOn: $settings.nightStack)
                    .font(.subheadline)
                    .tint(Theme.accent)
                    .disabled(camera.capabilities.supportsNightStack == false)
                Text(camera.capabilities.supportsNightStack
                     ? "Five identical frames averaged to cut noise. Needs a steady hand."
                     : "This iPhone cannot hold a long exposure, so no night stack is offered.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Keep RAW to develop again", isOn: $settings.keepRawForReDevelop)
                    .font(.subheadline)
                    .tint(Theme.accent)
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
            VStack(spacing: Theme.Space.small) {
                Toggle("Grid", isOn: $settings.grid).font(.subheadline).tint(Theme.accent)
                Toggle("Level", isOn: $settings.level).font(.subheadline).tint(Theme.accent)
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
            }
        }
    }

    private var permissionPanel: some View {
        Panel("Permissions") {
            VStack(spacing: Theme.Space.small) {
                permissionRow(title: "Camera", status: permissions.cameraLabel, granted: permissions.cameraAllowed)
                permissionRow(title: "Photos", status: permissions.photosLabel, granted: permissions.photosAllowed)
                Text("A denied permission cannot ask again. Use Open Settings to change it.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func permissionRow(title: String, status: String, granted: Bool) -> some View {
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
            Button("Open Settings") {
                Haptics.tap()
                permissions.openSettings()
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.bordered)
            .tint(Theme.accent)
        }
    }

    private var comparePanel: some View {
        Panel("Compare with the iPhone Camera") {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                Text("Shoot the same scene in Luma and in the Camera app, then load both here. You get a split slider and real measurements on the same pixels.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Haptics.tap()
                    showCompare = true
                } label: {
                    Label("Open Compare", systemImage: "rectangle.split.2x1")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
            }
        }
    }

    private var limitsPanel: some View {
        Panel("Real limits") {
            VStack(alignment: .leading, spacing: Theme.Space.tight) {
                limit("ProRAW is Apple's own format and is not available to third-party apps. Luma captures Bayer DNG where the iPhone offers it.")
                limit("48 MP stills are Apple's processed path. Luma's RAW path is the sensor's Bayer frame, which is usually 12 MP on a 48 MP iPhone.")
                limit("A phone cannot collect more light than the sensor gives. Luma wins on fine detail, contrast handling and control. Apple is still ahead in the darkest scenes, where its night mode combines longer, smarter captures.")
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
