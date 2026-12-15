import Foundation
import CoreGraphics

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
    /// The shooting mode, when the shot came from a low-light mode.
    var mode: String? = nil
    /// The calibration that was applied, when one was.
    var calibration: String? = nil
    /// Stage timings and memory, when the measurement harness was on.
    var metrics: EngineMetrics? = nil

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
    /// Degrees per second while the frame was shot. Zero when motion is unknown.
    var motionScore: Double = 0
    /// Seconds since boot, from the motion clock.
    var timestamp: TimeInterval = 0
}

/// What one shutter press produced.
struct CaptureBundle {
    var frames: [CapturedFrame]
    var referenceIndex: Int
    var usedNightStack: Bool
    var usedHDRStack: Bool
    var note: String?
    var mode: CaptureMode = .photo
    /// Frames the capture layer left out because the phone moved.
    var droppedFrames: Int = 0
    /// The phone roll at the press, in degrees. Zero when motion is unknown.
    var rollDegrees: Double = 0
    /// The interface orientation at the press, shared by preview and engine.
    var orientation: CaptureOrientation = .portrait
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
    var metrics: EngineMetrics? = nil
}
