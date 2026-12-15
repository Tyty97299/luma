import CoreImage
import Foundation
import ImageIO

/// Turns a capture file into a linear working image.
///
/// For a Bayer DNG we switch off every Apple adjustment the decoder offers:
/// no sharpening, no noise reduction, no local tone map, no boost, no contrast.
/// What is left is the demosaic and the lens shading correction — the decoding
/// steps, not Apple's photo look. Every tonal and colour decision after this is
/// Luma's own.
enum RawDeveloper {
    struct Options {
        var scale: Float = 1
        var lensCorrection: Bool = true
    }

    struct Output {
        var image: CIImage
        var source: String
        var orientation: Int
        var isRaw: Bool
    }

    static func develop(url: URL, options: Options) -> Output? {
        let isRaw = url.pathExtension.lowercased() == "dng"
        if isRaw, let filter = CIRAWFilter(imageURL: url) {
            // Keep the decoded pixels sensor-native: the engine applies the
            // recorded capture orientation once, together with straightening.
            filter.orientation = .up
            filter.isDraftModeEnabled = false
            filter.scaleFactor = max(0.1, min(options.scale, 1))
            filter.exposure = 0
            filter.boostAmount = 0
            filter.contrastAmount = 0
            filter.detailAmount = 0
            filter.sharpnessAmount = 0
            filter.luminanceNoiseReductionAmount = 0
            filter.colorNoiseReductionAmount = 0
            filter.localToneMapAmount = 0
            filter.isGamutMappingEnabled = false
            if filter.isLensCorrectionSupported {
                filter.isLensCorrectionEnabled = options.lensCorrection
            }

            guard let image = filter.outputImage else { return nil }
            let size = image.extent.size
            let megapixels = size.width * size.height / 1_000_000
            return Output(image: image,
                          source: String(format: "Bayer RAW, %.1f MP", megapixels),
                          orientation: exifOrientation(url: url),
                          isRaw: true)
        }

        guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: false]) else { return nil }
        let megapixels = image.extent.width * image.extent.height / 1_000_000
        return Output(image: image,
                      source: String(format: "device HEIF, %.1f MP", megapixels),
                      orientation: 1,
                      isRaw: false)
    }

    static func exifOrientation(url: URL) -> Int {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let orientation = properties[kCGImagePropertyOrientation] as? Int else { return 1 }
        return orientation
    }

    /// White balance gains for a target light temperature, normalised on green.
    static func whiteBalanceGains(kelvin: Double) -> (red: CGFloat, green: CGFloat, blue: CGFloat) {
        let gains = ColorScience.whiteBalanceGains(kelvin: kelvin)
        return (CGFloat(gains.red), 1, CGFloat(gains.blue))
    }
}
