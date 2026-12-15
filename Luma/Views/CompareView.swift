import PhotosUI
import SwiftUI

/// Side by side proof, not a claim: one Luma photo and one iPhone Camera photo,
/// a split slider, and three measurements taken on the same pixels.
struct CompareView: View {
    @ObservedObject var library: ShotLibrary

    @Environment(\.dismiss) private var dismiss
    @State private var lumaShot: Shot?
    @State private var lumaImage: UIImage?
    @State private var appleItem: PhotosPickerItem?
    @State private var appleImage: UIImage?
    @State private var split: CGFloat = 0.5
    @State private var lumaMetrics: ImageMetrics?
    @State private var appleMetrics: ImageMetrics?
    @State private var isLoading = false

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
                Text("No Luma photos yet.")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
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
        Panel("2. Pick the same scene from the iPhone Camera") {
            HStack {
                PhotosPicker(selection: $appleItem, matching: .images) {
                    Label(appleImage == nil ? "Choose a photo" : "Choose another", systemImage: "photo.badge.plus")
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
        }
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
            .frame(height: 420)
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
                }
            } else {
                HStack(spacing: Theme.Space.tight) {
                    ProgressView().tint(Theme.accent)
                    Text("Measuring")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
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
                Text("Pick a Luma photo above, then the photo of the same scene from the Camera app.")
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
        lumaShot = shot
        lumaImage = UIImage(contentsOfFile: library.imageURL(for: shot).path)
        measure()
    }

    private func loadApplePhoto(_ item: PhotosPickerItem) async {
        isLoading = true
        defer { isLoading = false }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else { return }
        appleImage = image
        measure()
    }

    private func measure() {
        guard let lumaImage, let appleImage,
              let lumaCG = lumaImage.cgImage, let appleCG = appleImage.cgImage else { return }
        let shortEdge = min(1600, min(max(lumaCG.width, lumaCG.height), max(appleCG.width, appleCG.height)))
        lumaMetrics = MetricsCalculator.metrics(for: lumaImage, longEdge: shortEdge)
        appleMetrics = MetricsCalculator.metrics(for: appleImage, longEdge: shortEdge)
    }
}
