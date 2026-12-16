import SwiftUI
import UIKit

/// Every photo Luma saved, with EXIF, re-develop, share and delete.
struct GalleryView: View {
    @ObservedObject var library: ShotLibrary
    @ObservedObject var settings: LumaSettings
    @ObservedObject var camera: CameraController

    @Environment(\.dismiss) private var dismiss
    @State private var selected: Shot?

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 6)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if library.shots.isEmpty {
                    emptyState
                } else {
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(library.shots) { shot in
                            Button {
                                Haptics.tap()
                                selected = shot
                            } label: {
                                thumbnail(shot)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Photo, \(shot.pixelText), \(shot.look)")
                        }
                    }
                    .padding(.horizontal, Theme.Space.small)
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Luma photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $selected) { shot in
                ShotDetailView(shot: shot,
                               library: library,
                               settings: settings,
                               camera: camera)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: Theme.Space.small) {
            Image(systemName: "camera.aperture")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(Theme.textTertiary)
            Text("No photos yet")
                .font(Theme.TypeScale.headline)
                .foregroundStyle(Theme.textPrimary)
            Text("Photos you take with Luma appear here, ready to share or develop again.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button {
                Haptics.tap()
                dismiss()
            } label: {
                Label("Take a photo", systemImage: "camera.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, Theme.Space.medium)
                    .padding(.vertical, 12)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.lumaPrimary)
            .accessibilityIdentifier("gallery-empty-action")
            .padding(.top, Theme.Space.tight)
        }
        .padding(Theme.Space.large)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func thumbnail(_ shot: Shot) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottomLeading) {
                if let image = library.thumbnail(for: shot) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Rectangle().fill(Theme.surface)
                }
                Text(shot.megapixelText)
                    .font(.system(size: 9, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(.black.opacity(0.45)))
                    .padding(5)
            }
            .frame(width: proxy.size.width, height: proxy.size.width)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// One photo at full size, with its real numbers and the re-develop controls.
struct ShotDetailView: View {
    let shot: Shot
    @ObservedObject var library: ShotLibrary
    @ObservedObject var settings: LumaSettings
    @ObservedObject var camera: CameraController

    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    @State private var shareItem: ShareItem?
    @State private var showRedevelop = false
    @State private var isWorking = false
    @State private var progress: Double = 0
    @State private var stage = ""
    @State private var message: String?
    @State private var confirmDelete = false
    @State private var newLook: Look = .standard
    @State private var newDenoise: Double = 0.45

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Space.medium) {
                    image
                    if let message {
                        Text(message)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    exifPanel
                    if showRedevelop {
                        redevelopPanel
                    }
                    actions
                }
                .padding(Theme.Space.screen)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(shot.megapixelText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $shareItem) { item in
                ShareSheet(items: [item.url])
            }
            .confirmationDialog("Delete this photo?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete from Luma and Photos", role: .destructive) {
                    Task {
                        await library.delete(shot)
                        Haptics.success()
                        dismiss()
                    }
                }
                Button("Keep", role: .cancel) {}
            } message: {
                Text("This removes Luma's copy and the copy in your photo library.")
            }
            .onAppear {
                newLook = Look(rawValue: shot.look) ?? .standard
                newDenoise = shot.denoise
            }
        }
    }

    private var image: some View {
        Group {
            if let image = UIImage(contentsOfFile: library.imageURL(for: shot).path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                scale = min(max(baseScale * value, 1), 6)
                                if scale <= 1 { offset = .zero }
                            }
                            .onEnded { _ in
                                baseScale = scale
                                if scale <= 1 { offset = .zero; baseOffset = .zero } else { baseOffset = offset }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 4)
                            .onChanged { value in
                                guard scale > 1 else { return }
                                let limit = 80 * (scale - 1)
                                offset = CGSize(width: min(max(baseOffset.width + value.translation.width, -limit), limit),
                                                height: min(max(baseOffset.height + value.translation.height, -limit), limit))
                            }
                            .onEnded { _ in baseOffset = offset }
                    )
                    .onTapGesture(count: 2) {
                        Haptics.tap()
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                            scale = scale > 1 ? 1 : 2.4
                            baseScale = scale
                            offset = .zero
                            baseOffset = .zero
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .fill(Theme.surface)
                    .frame(height: 220)
                    .overlay(Text("The file is missing").foregroundStyle(Theme.textSecondary))
            }
        }
    }

    private var exifPanel: some View {
        Panel("What the file says") {
            VStack(spacing: 10) {
                InfoRow(title: "Resolution", value: shot.pixelText, detail: shot.megapixelText)
                InfoRow(title: "Lens", value: shot.lensName.isEmpty ? "—" : shot.lensName)
                InfoRow(title: "ISO", value: "\(Int(shot.iso))")
                InfoRow(title: "Shutter", value: Format.shutter(shot.shutterSeconds))
                InfoRow(title: "Focal length", value: Format.focal(shot.focalLengthMM))
                InfoRow(title: "Format", value: formatLabel, detail: shot.isRawOnly ? "Unprocessed sensor file" : "10-bit Display P3")
                InfoRow(title: "Look", value: (Look(rawValue: shot.look) ?? .standard).title)
                InfoRow(title: "Frames merged", value: "\(shot.frameCount)", detail: shot.mergeNote ?? "Single frame")
                InfoRow(title: "Engine time", value: "\(shot.developMilliseconds) ms")
                if let metrics = shot.metrics {
                    InfoRow(title: "Measured run",
                            value: "\(metrics.totalMilliseconds) ms · peak \(metrics.peakMegabytes) MB",
                            detail: metrics.stageText)
                    InfoRow(title: "Thermal", value: "\(metrics.thermalStart) → \(metrics.thermalEnd)",
                            detail: metrics.droppedFrames > 0 ? "\(metrics.droppedFrames) frame(s) dropped" : "no frames dropped")
                }
                InfoRow(title: "Source", value: shot.engineSource, valueIsLong: true)
                InfoRow(title: "Size", value: bytesText)
            }
        }
    }

    private var redevelopPanel: some View {
        Panel("Develop again") {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                Text("Uses the RAW frames kept on this iPhone. Nothing is reshot.")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
                GlassSegmented(items: Look.allCases, title: { $0.title }, selection: $newLook)
                HStack {
                    Text("Denoise")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                    Slider(value: $newDenoise, in: 0...1)
                        .tint(Theme.accent)
                    Text(String(format: "%.0f%%", newDenoise * 100))
                        .font(Theme.TypeScale.figure(.caption))
                        .foregroundStyle(Theme.textPrimary)
                }
                if isWorking {
                    ProgressView(value: progress) { Text(stage) }
                        .tint(Theme.accent)
                }
                Button {
                    Task { await redevelop() }
                } label: {
                    Text(isWorking ? "Developing" : "Develop with this look")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.lumaPrimary)
                .disabled(isWorking || shot.hasRawSource == false)
                if shot.hasRawSource == false {
                    Text("The RAW frames for this photo were removed. Only the last 6 photos keep them.")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                }
            }
        }
    }

    private var actions: some View {
        VStack(spacing: Theme.Space.tight) {
            Button {
                Haptics.tap()
                showRedevelop.toggle()
            } label: {
                Label("Develop again", systemImage: "wand.and.rays")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.bordered)

            Button {
                Haptics.tap()
                shareItem = ShareItem(url: library.imageURL(for: shot))
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.bordered)

            Button(role: .destructive) {
                Haptics.tap()
                confirmDelete = true
            } label: {
                Label("Delete", systemImage: "trash")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.bordered)
            .tint(Theme.danger)
        }
        .tint(Theme.textPrimary)
    }

    private var formatLabel: String {
        guard let format = OutputFormat(rawValue: shot.format) else { return "HEIF" }
        return format == .heif ? "HEIF" : format.title
    }

    private var bytesText: String {
        ByteCountFormatter.string(fromByteCount: Int64(shot.fileBytes), countStyle: .file)
    }

    private func redevelop() async {
        guard let bundle = library.rawBundle(for: shot) else {
            message = "The RAW frames are no longer on this iPhone."
            return
        }
        isWorking = true
        progress = 0.05
        stage = "Preparing"
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-redevelop-\(UUID().uuidString).heic")
        defer { try? FileManager.default.removeItem(at: output) }
        let prepared = ShotPipeline.engineBundle(from: bundle)
        let request = LumaEngine.Request(bundle: prepared,
                                         look: newLook,
                                         denoise: newDenoise,
                                         hdrEnabled: true,
                                         nightEnabled: true,
                                         manualKelvin: nil,
                                         outputURL: output,
                                         mode: bundle.mode,
                                         straightenHorizon: settings.straightenHorizon)
        do {
            let developed = try await Task.detached(priority: .userInitiated) {
                try LumaEngine.shared.develop(request) { value, text in
                    DispatchQueue.main.async {
                        progress = value
                        stage = text
                    }
                }
            }.value
            _ = try await library.save(developed: developed,
                                       heifURL: output,
                                       rawURL: nil,
                                       bundle: bundle,
                                       look: newLook,
                                       denoise: newDenoise,
                                       format: .heif,
                                       keepRaw: false)
            message = "Saved a new version with the \(newLook.title) look."
            Haptics.success()
        } catch {
            message = error.localizedDescription
            Haptics.error()
        }
        isWorking = false
    }
}
