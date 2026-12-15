import Combine
import Foundation

/// Per-lens engine settings.
///
/// The 0.5x and the 5x are different sensors with different noise, so they do
/// not share a denoise strength or a detail amount.
struct LensTuning: Codable {
    var lensID: String
    var displayZoom: Double
    var denoiseScale: Double
    var detailAmount: Double
    var contrast: Double
    var saturation: Double
    var updatedAt: Date

    static func standard(lensID: String, displayZoom: Double) -> LensTuning {
        let denoise: Double
        let detail: Double
        let contrast: Double
        switch displayZoom {
        case ..<0.8:
            // Ultra wide: smaller sensor, more noise, softer corners.
            denoise = 1.18
            detail = 0.92
            contrast = 1.0
        case 0.8..<1.4:
            denoise = 1.0
            detail = 1.0
            contrast = 1.0
        case 1.4..<2.5:
            denoise = 0.96
            detail = 1.04
            contrast = 1.01
        case 2.5..<4.0:
            denoise = 0.92
            detail = 1.06
            contrast = 1.02
        default:
            // 5x and beyond: longest lens, least light.
            denoise = 1.08
            detail = 1.0
            contrast = 1.02
        }
        return LensTuning(lensID: lensID,
                          displayZoom: displayZoom,
                          denoiseScale: denoise,
                          detailAmount: detail,
                          contrast: contrast,
                          saturation: 1.0,
                          updatedAt: Date())
    }
}

/// Keeps the tuning table on the phone.
final class LensTuningStore: ObservableObject {
    @Published private(set) var tunings: [String: LensTuning] = [:]

    private let url: URL
    private let fileManager = FileManager.default

    init() {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let folder = support.appendingPathComponent("Luma", isDirectory: true)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("lens-tuning.json")
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([String: LensTuning].self, from: data) {
            tunings = decoded
        }
    }

    func tuning(for lensID: String, displayZoom: Double) -> LensTuning {
        if let existing = tunings[lensID] { return existing }
        let created = LensTuning.standard(lensID: lensID, displayZoom: displayZoom)
        tunings[lensID] = created
        save()
        return created
    }

    func update(_ tuning: LensTuning) {
        var changed = tuning
        changed.updatedAt = Date()
        tunings[tuning.lensID] = changed
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(tunings) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
