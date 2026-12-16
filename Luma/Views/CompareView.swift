import PhotosUI
import SwiftUI
import UIKit

/// Side by side proof, not a claim: one Luma photo and one iPhone Camera photo,
/// a split slider, and three measurements taken on the same pixels.
struct CompareView: View {
    @ObservedObject var library: ShotLibrary

    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var lumaShot: Shot?
    @State private var lumaImage: UIImage?
    @State private var appleItem: PhotosPickerItem?
    @State private var appleImage: UIImage?
    @State private var appleData: Data?
    @State private var split: CGFloat = 0.5
    @State private var lumaMetrics: ImageMetrics?
    @State private var appleMetrics: ImageMetrics?
    @State private var isLoading = false
    @State private var isMeasuring = false
    @State private var measureTask: Task<Void, Never>?
    @State private var loadMessage: String?
    @State private var records: [CompareRecord] = []
    @State private var logMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Space.gutter) {
                    intro
                    lumaPicker
                    applePicker
                    if let lumaImage, let appleImage {
                        comparison(lumaImage, appleImage)
                        metricsPanel
                    } else {
                        emptyState
                    }
                    logPanel
                }
                .padding(Theme.Space.screen)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Compare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onChange(of: appleItem) { _, item in
                guard let item else { return }
                Task { await loadApplePhoto(item) }
            }
            .task { loadLog() }
            .onDisappear { measureTask?.cancel() }
        }
    }

    private var intro: some View {
        Panel("How to read this") {
            Text("Both photos are resampled to the same long edge before measuring, so a 48 MP file does not win by having more pixels. Sharpness is the variance of a Laplacian: more detail, higher number. Noise is the spread in the flattest patches: lower is cleaner. Range is the distance in stops between the 1st and 99th percentile of luminance.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var lumaPicker: some View {
        Panel("1. Pick a Luma photo") {
            if library.shots.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.tight) {
                    HStack(spacing: 8) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                        Text("No Luma photos yet")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                    }
                    Text("Close Compare, take a photo in Luma, then come back and pick both photos.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("compare-empty-message")
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(library.shots) { shot in
                            Button {
                                Haptics.tap()
                                selectLuma(shot)
                            } label: {
                                Group {
                                    if let image = library.thumbnail(for: shot) {
                                        Image(uiImage: image)
                                            .resizable()
                                            .scaledToFill()
                                    } else {
                                        Rectangle().fill(Theme.chipFill)
                                    }
                                }
                                .frame(width: 62, height: 62)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(lumaShot?.id == shot.id ? Theme.accent : Color.clear, lineWidth: 2)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Luma photo \(shot.pixelText)")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var applePicker: some View {
        let needsAppleImage = appleImage == nil
        return Panel("2. Pick the same scene from the iPhone Camera") {
            HStack {
                PhotosPicker(selection: $appleItem, matching: .images) {
                    Label(needsAppleImage ? "Choose a photo" : "Choose another", systemImage: "photo.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
                .tint(Theme.accent)
                if let appleImage {
                    Image(uiImage: appleImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            Text("The picker only reads the photo you choose. Luma makes no network call.")
                .font(.caption2)
                .foregroundStyle(Theme.textTertiary)
            if let loadMessage {
                Text(loadMessage)
                    .font(.caption)
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var comparisonHeight: CGFloat {
        verticalSizeClass == .compact ? 260 : 420
    }

    private func comparison(_ luma: UIImage, _ apple: UIImage) -> some View {
        VStack(spacing: Theme.Space.tight) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Image(uiImage: apple)
                        .resizable()
                        .scaledToFit()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                    Image(uiImage: luma)
                        .resizable()
                        .scaledToFit()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: proxy.size.width * split)
                        }
                    Rectangle()
                        .fill(.white)
                        .frame(width: 2)
                        .shadow(color: .black.opacity(0.5), radius: 2)
                        .offset(x: proxy.size.width * split)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            split = min(max(value.location.x / proxy.size.width, 0.02), 0.98)
                        }
                )
            }
            .frame(height: comparisonHeight)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))

            HStack {
                Text("LUMA").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(Theme.accent)
                Spacer()
                Text("iPhone CAMERA").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private var metricsPanel: some View {
        Panel("Measured on the same pixels") {
            if let lumaMetrics, let appleMetrics {
                VStack(spacing: 12) {
                    metricRow("Sharpness (edge variance)",
                              luma: String(format: "%.2f", lumaMetrics.sharpness),
                              apple: String(format: "%.2f", appleMetrics.sharpness),
                              higherIsBetter: true,
                              lumaValue: lumaMetrics.sharpness,
                              appleValue: appleMetrics.sharpness)
                    metricRow("Noise (flat patch spread)",
                              luma: String(format: "%.2f", lumaMetrics.noise),
                              apple: String(format: "%.2f", appleMetrics.noise),
                              higherIsBetter: false,
                              lumaValue: lumaMetrics.noise,
                              appleValue: appleMetrics.noise)
                    metricRow("Dynamic range",
                              luma: String(format: "%.1f stops", lumaMetrics.dynamicRange),
                              apple: String(format: "%.1f stops", appleMetrics.dynamicRange),
                              higherIsBetter: true,
                              lumaValue: lumaMetrics.dynamicRange,
                              appleValue: appleMetrics.dynamicRange)
                    Divider().background(Theme.hairline)
                    HStack {
                        Text("Clipped highlights")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Text(String(format: "%.1f%% / %.1f%%", lumaMetrics.highlightPercent, appleMetrics.highlightPercent))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.textPrimary)
                    }
                    HStack {
                        Text("Clipped shadows")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Text(String(format: "%.1f%% / %.1f%%", lumaMetrics.shadowPercent, appleMetrics.shadowPercent))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.textPrimary)
                    }
                    Text("Luma / iPhone Camera · measured at \(lumaMetrics.longEdge) px long edge")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        Haptics.tap()
                        saveResult()
                    } label: {
                        Label("Save this result", systemImage: "square.and.arrow.down")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.accent)
                }
            } else if isMeasuring {
                HStack(spacing: Theme.Space.tight) {
                    ProgressView().tint(Theme.accent)
                    Text("Measuring")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            } else {
                Text("These photos could not be measured. Try another pair.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func metricRow(_ title: String, luma: String, apple: String, higherIsBetter: Bool, lumaValue: Double, appleValue: Double) -> some View {
        let lumaWins = higherIsBetter ? lumaValue > appleValue : lumaValue < appleValue
        return HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            Text(luma)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(lumaWins ? Theme.success : Theme.textPrimary)
            Text("/")
                .font(.caption)
                .foregroundStyle(Theme.textTertiary)
            Text(apple)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(lumaWins ? Theme.textPrimary : Theme.warning)
        }
    }

    private var emptyState: some View {
        Panel("Waiting for two photos") {
            VStack(alignment: .leading, spacing: Theme.Space.tight) {
                Text(library.shots.isEmpty
                     ? "Compare needs a Luma photo first. Close Compare, take a photo in Luma, then come back."
                     : "Pick a Luma photo above, then the photo of the same scene from the Camera app.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if isLoading {
                    ProgressView().tint(Theme.accent)
                }
            }
        }
    }

    // MARK: - Loading

    private func selectLuma(_ shot: Shot) {
        measureTask?.cancel()
        lumaShot = shot
        guard let image = UIImage(contentsOfFile: library.imageURL(for: shot).path) else {
            lumaImage = nil
            lumaMetrics = nil
            appleMetrics = nil
            isMeasuring = false
            loadMessage = "That Luma photo could not be opened."
            return
        }
        lumaImage = image
        loadMessage = nil
        measureAsync()
    }

    private func loadApplePhoto(_ item: PhotosPickerItem) async {
        isLoading = true
        defer { isLoading = false }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else {
            loadMessage = "That photo could not be loaded. Try another."
            return
        }
        appleImage = image
        appleData = data
        loadMessage = nil
        measureAsync()
    }

    /// Measure off the main thread so large photos never freeze the screen.
    private func measureAsync() {
        measureTask?.cancel()
        guard let lumaImage, let lumaShot, let appleData,
              let lumaCG = lumaImage.cgImage, let appleCG = appleImage?.cgImage else {
            lumaMetrics = nil
            appleMetrics = nil
            isMeasuring = false
            return
        }
        let lumaURL = library.imageURL(for: lumaShot)
        let longEdge = min(1600, min(max(lumaCG.width, lumaCG.height), max(appleCG.width, appleCG.height)))
        lumaMetrics = nil
        appleMetrics = nil
        isMeasuring = true
        measureTask = Task {
            let measured = await Task.detached(priority: .userInitiated) {
                (MetricsCalculator.metrics(for: lumaURL, longEdge: longEdge),
                 MetricsCalculator.metrics(forImageData: appleData, longEdge: longEdge))
            }.value
            guard !Task.isCancelled else { return }
            lumaMetrics = measured.0
            appleMetrics = measured.1
            isMeasuring = false
        }
    }

    // MARK: - Tuning log

    private var logURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = support.appendingPathComponent("Luma", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("compare-log.json")
    }

    private func loadLog() {
        guard let data = try? Data(contentsOf: logURL),
              let decoded = try? JSONDecoder().decode([CompareRecord].self, from: data) else { return }
        records = decoded
    }

    private func saveResult() {
        guard let lumaMetrics, let appleMetrics else { return }
        let record = CompareRecord(id: UUID(),
                                   date: Date(),
                                   lumaSharpness: lumaMetrics.sharpness,
                                   appleSharpness: appleMetrics.sharpness,
                                   lumaNoise: lumaMetrics.noise,
                                   appleNoise: appleMetrics.noise,
                                   lumaRange: lumaMetrics.dynamicRange,
                                   appleRange: appleMetrics.dynamicRange,
                                   lumaPixels: lumaShot?.pixelText ?? "—",
                                   applePixels: appleImage.map { "\(Int($0.size.width)) x \(Int($0.size.height))" } ?? "—",
                                   lumaMilliseconds: lumaShot?.metrics?.totalMilliseconds,
                                   lumaPeakMB: lumaShot?.metrics?.peakMegabytes)
        records.insert(record, at: 0)
        if records.count > 40 {
            records.removeLast(records.count - 40)
        }
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: logURL, options: .atomic)
        logMessage = "Saved. \(records.count) result\(records.count == 1 ? "" : "s") in the log."
        Haptics.success()
    }

    private var logPanel: some View {
        Panel("Tuning log") {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                if records.isEmpty {
                    Text("No saved results yet. Save a comparison to build a record you can tune the engine from.")
                        .font(.caption)
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(records.prefix(5)) { record in
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.tight) {
                            Text(record.date, format: .dateTime.day().month().hour().minute())
                                .font(.caption2)
                                .foregroundStyle(Theme.textTertiary)
                            Spacer()
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(String(format: "sharp %.1f / %.1f · noise %.2f / %.2f · range %.1f / %.1f",
                                            record.lumaSharpness, record.appleSharpness,
                                            record.lumaNoise, record.appleNoise,
                                            record.lumaRange, record.appleRange))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Theme.textSecondary)
                                    .multilineTextAlignment(.trailing)
                                if let milliseconds = record.lumaMilliseconds,
                                   let peak = record.lumaPeakMB {
                                    Text("engine \(milliseconds) ms · peak \(peak) MB")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(Theme.textTertiary)
                                }
                            }
                        }
                    }
                    Text("Luma / iPhone Camera. The log stays on this iPhone.")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                }
                if let logMessage {
                    Text(logMessage)
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }
}

private struct CompareRecord: Codable, Identifiable {
    var id: UUID
    var date: Date
    var lumaSharpness: Double
    var appleSharpness: Double
    var lumaNoise: Double
    var appleNoise: Double
    var lumaRange: Double
    var appleRange: Double
    var lumaPixels: String
    var applePixels: String
    var lumaMilliseconds: Int? = nil
    var lumaPeakMB: Int? = nil
}
