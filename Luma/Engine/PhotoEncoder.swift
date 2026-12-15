import Foundation

#if canImport(ImageIO) && canImport(CoreGraphics) && canImport(UniformTypeIdentifiers)
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// The photo note values that go into the final HEIF file.
///
/// Foundation-only inputs, so the encoder can be checked by the save round-trip
/// test without a camera. `orientation` is the EXIF orientation tag: 1 when the
/// pixels are upright (for example after straightening), 6 when the pixels are
/// stored in landscape order for a portrait shot that was not turned upright.
struct PhotoNoteMetadata {
    var iso: Float
    var exposureSeconds: Double
    var focalLengthMM: Double
    var lensName: String
    var modeTitle: String
    var orientation: UInt32 = 1
    var date: Date = Date()
}

enum PhotoEncoderError: Error {
    case encodeFailed
}

/// Writes the finished HEIF with the metadata Luma promises in the file itself.
/// The note uses ASCII only: ImageIO writes non-ASCII EXIF UserComment text as
/// UTF-8 under an ASCII marker, and reading it back turns characters such as
/// the middle dot into "?".
enum PhotoEncoder {
    static let softwareName = "Luma 1.0.1"

    static func exifDateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: date)
    }

    static func heifProperties(_ metadata: PhotoNoteMetadata) -> [CFString: Any] {
        let exif: [CFString: Any] = [
            kCGImagePropertyExifISOSpeedRatings: [Int(metadata.iso.rounded())],
            kCGImagePropertyExifExposureTime: metadata.exposureSeconds,
            kCGImagePropertyExifFocalLength: metadata.focalLengthMM,
            kCGImagePropertyExifLensModel: metadata.lensName,
            kCGImagePropertyExifDateTimeOriginal: exifDateString(metadata.date),
            kCGImagePropertyExifUserComment: "Luma engine - \(metadata.modeTitle)"
        ]
        return [
            kCGImagePropertyOrientation: metadata.orientation,
            kCGImagePropertyColorModel: "RGB",
            kCGImagePropertyProfileName: "Display P3",
            kCGImagePropertyExifDictionary: exif,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFSoftware: softwareName],
            kCGImagePropertyExifDictionary: exif,
            kCGImageDestinationLossyCompressionQuality: 1.0
        ]
    }

    static func writeHEIF(_ image: CGImage, to url: URL, metadata: PhotoNoteMetadata) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL,
                                                                UTType.heic.identifier as CFString,
                                                                1,
                                                                nil) else { throw PhotoEncoderError.encodeFailed }
        CGImageDestinationAddImage(destination, image, heifProperties(metadata) as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw PhotoEncoderError.encodeFailed }
    }
}
#endif
