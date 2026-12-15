import CoreGraphics
import Foundation

/// One photo taken with Luma, as stored on disk and in the photo library.
struct Shot: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var createdAt: Date
    /// The photo library asset, when the library accepted the saved file.
    var assetIdentifier: String?
    /// The final HEIF or DNG in the app's own folder.
    var fileName: String
    /// The library size of the file that was saved.
    var fileBytes: Int
    var pixelWidth: Int
    var pixelHeight: Int
    var isRawOnly: Bool
    var hasRawSource: Bool
    var look: String
    var denoise: Double
    var format: String
    var lensName: String
    var iso: Float
    var shutterSeconds: Double
    var focalLengthMM: Double
    var frameCount: Int
    var merged: Bool
    var mergeNote: String?
    var developMilliseconds: Int
    var engineSource: String

    var pixelText: String { "\(pixelWidth) x \(pixelHeight)" }
    var megapixelText: String { String(format: "%.1f MP", Double(pixelWidth * pixelHeight) / 1_000_000) }
}

/// A frame straight from the camera, before the engine touches it.
struct CapturedFrame {
    var url: URL
    var isRaw: Bool
    var iso: Float
    var exposureSeconds: Double
    var width: Int
    var height: Int
    var focalLengthMM: Double
    var lensName: String
    var exposureBias: Float
}

/// What one shutter press produced.
struct CaptureBundle {
    var frames: [CapturedFrame]
    var referenceIndex: Int
    var usedNightStack: Bool
    var usedHDRStack: Bool
    var note: String?
}

/// What the engine returned.
struct DevelopedPhoto {
    var url: URL
    var pixelWidth: Int
    var pixelHeight: Int
    var milliseconds: Int
    var merged: Bool
    var mergeNote: String?
    var sourceNote: String
    var thumbnail: CGImage?
}
