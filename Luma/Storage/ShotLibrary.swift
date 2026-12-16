import Combine
import Foundation
import ImageIO
import Photos
import UIKit

/// Keeps Luma's own copy of every shot, plus the RAW frames the last few shots
/// came from, so a look can be changed later without shooting again.
@MainActor
final class ShotLibrary: ObservableObject {
    @Published private(set) var shots: [Shot] = []
    @Published private(set) var lastMessage: String?
    @Published private(set) var isWorking = false

    private let fileManager = FileManager.default
    private let root: URL
    private let photosFolder: URL
    private let rawFolder: URL
    private let indexURL: URL
    private var thumbnails = NSCache<NSString, UIImage>()

    /// The number of shots whose RAW frames stay on disk.
    private let rawKeepCount = 6

    struct RawRecord: Codable {
        var fileName: String
        var iso: Float
        var exposureSeconds: Double
        var focalLengthMM: Double
        var lensName: String
        var isRaw: Bool
    }

    private struct RawBundleRecord: Codable {
        var frames: [RawRecord]
        var referenceIndex: Int
        var orientation: String?
        var rollDegrees: Double?
        var mode: String?
    }

    init() {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        root = support.appendingPathComponent("Luma", isDirectory: true)
        photosFolder = root.appendingPathComponent("Photos", isDirectory: true)
        rawFolder = root.appendingPathComponent("Raw", isDirectory: true)
        indexURL = root.appendingPathComponent("shots.json")
        thumbnails.countLimit = 80
        for folder in [root, photosFolder, rawFolder] {
            try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        load()
    }

    // MARK: - Index

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([Shot].self, from: data) else { return }
        shots = decoded.sorted { $0.createdAt > $1.createdAt }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(shots) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    // MARK: - Save

    func save(developed: DevelopedPhoto,
              heifURL: URL,
              rawURL: URL?,
              bundle: CaptureBundle,
              look: Look,
              denoise: Double,
              format: OutputFormat,
              keepRaw: Bool,
              metrics: EngineMetrics? = nil,
              mode: CaptureMode = .photo) async throws -> Shot {
        let identifier = UUID()
        let reference = bundle.frames[min(max(bundle.referenceIndex, 0), bundle.frames.count - 1)]

        var savedFileURL: URL
        var isRawOnly = false
        if format == .raw, let rawURL {
            let destination = photosFolder.appendingPathComponent("\(identifier.uuidString).dng")
            try? fileManager.removeItem(at: destination)
            try fileManager.copyItem(at: rawURL, to: destination)
            savedFileURL = destination
            isRawOnly = true
        } else {
            let destination = photosFolder.appendingPathComponent("\(identifier.uuidString).heic")
            try? fileManager.removeItem(at: destination)
            try fileManager.copyItem(at: heifURL, to: destination)
            savedFileURL = destination
        }

        if keepRaw {
            storeRawFrames(bundle, identifier: identifier)
        }

        let bytes = (try? fileManager.attributesOfItem(atPath: savedFileURL.path)[.size] as? Int) ?? 0
        var shot = Shot(id: identifier,
                        createdAt: Date(),
                        assetIdentifier: nil,
                        fileName: savedFileURL.lastPathComponent,
                        fileBytes: bytes,
                        pixelWidth: developed.pixelWidth,
                        pixelHeight: developed.pixelHeight,
                        isRawOnly: isRawOnly,
                        hasRawSource: keepRaw,
                        look: look.rawValue,
                        denoise: denoise,
                        format: format.rawValue,
                        lensName: reference.lensName,
                        iso: reference.iso,
                        shutterSeconds: reference.exposureSeconds,
                        focalLengthMM: reference.focalLengthMM,
                        frameCount: bundle.frames.count,
                        merged: developed.merged,
                        mergeNote: developed.mergeNote,
                        developMilliseconds: developed.milliseconds,
                        engineSource: developed.sourceNote,
                        mode: mode == .photo ? nil : mode.rawValue,
                        calibration: nil,
                        metrics: metrics)

        if let localIdentifier = try? await addToPhotoLibrary(file: savedFileURL,
                                                              alternateRaw: isRawOnly ? nil : (format == .rawPlusHeif ? rawURL : nil),
                                                              isRawOnly: isRawOnly) {
            shot.assetIdentifier = localIdentifier
            lastMessage = "Saved to Photos."
        } else {
            lastMessage = "Kept in Luma. Allow Photos access to add new shots to your library."
        }

        shots.insert(shot, at: 0)
        persist()
        pruneRawFolders()
        return shot
    }

    private func addToPhotoLibrary(file: URL, alternateRaw: URL?, isRawOnly: Bool) async throws -> String? {
        var placeholder: String?
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, fileURL: file, options: nil)
            if let alternateRaw, isRawOnly == false {
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = false
                request.addResource(with: .alternatePhoto, fileURL: alternateRaw, options: options)
            }
            placeholder = request.placeholderForCreatedAsset?.localIdentifier
        }
        return placeholder
    }

    private func storeRawFrames(_ bundle: CaptureBundle, identifier: UUID) {
        let folder = rawFolder.appendingPathComponent(identifier.uuidString, isDirectory: true)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        var records: [RawRecord] = []
        for frame in bundle.frames {
            let destination = folder.appendingPathComponent(frame.url.lastPathComponent)
            try? fileManager.removeItem(at: destination)
            guard (try? fileManager.copyItem(at: frame.url, to: destination)) != nil else { continue }
            records.append(RawRecord(fileName: frame.url.lastPathComponent,
                                     iso: frame.iso,
                                     exposureSeconds: frame.exposureSeconds,
                                     focalLengthMM: frame.focalLengthMM,
                                     lensName: frame.lensName,
                                     isRaw: frame.isRaw))
        }
        let bundleRecord = RawBundleRecord(frames: records,
                                           referenceIndex: bundle.referenceIndex,
                                           orientation: bundle.orientation.rawValue,
                                           rollDegrees: bundle.rollDegrees,
                                           mode: bundle.mode.rawValue)
        if let data = try? JSONEncoder().encode(bundleRecord) {
            try? data.write(to: folder.appendingPathComponent("frames.json"), options: .atomic)
        }
    }

    private func pruneRawFolders() {
        guard shots.count > rawKeepCount else { return }
        let keep = Set(shots.prefix(rawKeepCount).map { $0.id.uuidString })
        let folders = (try? fileManager.contentsOfDirectory(at: rawFolder, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where keep.contains(folder.lastPathComponent) == false {
            try? fileManager.removeItem(at: folder)
        }
    }

    // MARK: - Read

    func imageURL(for shot: Shot) -> URL {
        photosFolder.appendingPathComponent(shot.fileName)
    }

    func thumbnail(for shot: Shot) -> UIImage? {
        let key = shot.id.uuidString as NSString
        if let cached = thumbnails.object(forKey: key) { return cached }
        let url = imageURL(for: shot)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 640,
            kCGImageSourceShouldCacheImmediately: true
        ]
        let image: UIImage?
        if let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
           let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            image = UIImage(cgImage: cgImage)
        } else {
            image = UIImage(contentsOfFile: url.path)
        }
        guard let image else { return nil }
        thumbnails.setObject(image, forKey: key)
        return image
    }

    func rawBundle(for shot: Shot) -> CaptureBundle? {
        let folder = rawFolder.appendingPathComponent(shot.id.uuidString, isDirectory: true)
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("frames.json")),
              let record = try? JSONDecoder().decode(RawBundleRecord.self, from: data) else { return nil }
        let frames: [CapturedFrame] = record.frames.compactMap { frame in
            let url = folder.appendingPathComponent(frame.fileName)
            guard fileManager.fileExists(atPath: url.path) else { return nil }
            return CapturedFrame(url: url,
                                 isRaw: frame.isRaw,
                                 iso: frame.iso,
                                 exposureSeconds: frame.exposureSeconds,
                                 width: 0,
                                 height: 0,
                                 focalLengthMM: frame.focalLengthMM,
                                 lensName: frame.lensName,
                                 exposureBias: 0)
        }
        guard frames.count == record.frames.count, frames.isEmpty == false else { return nil }
        return CaptureBundle(frames: frames,
                             referenceIndex: min(max(record.referenceIndex, 0), frames.count - 1),
                             usedNightStack: frames.count > 1,
                             usedHDRStack: frames.count > 2,
                             note: nil,
                             mode: CaptureMode(rawValue: record.mode ?? "") ?? .photo,
                             droppedFrames: 0,
                             rollDegrees: record.rollDegrees ?? 0,
                             orientation: CaptureOrientation(rawValue: record.orientation ?? "") ?? .portrait)
    }

    // MARK: - Delete

    func delete(_ shot: Shot) async {
        if let identifier = shot.assetIdentifier {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil)
            if assets.count > 0 {
                try? await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.deleteAssets(assets)
                }
            }
        }
        try? fileManager.removeItem(at: imageURL(for: shot))
        try? fileManager.removeItem(at: rawFolder.appendingPathComponent(shot.id.uuidString, isDirectory: true))
        thumbnails.removeObject(forKey: shot.id.uuidString as NSString)
        shots.removeAll { $0.id == shot.id }
        persist()
    }
}
