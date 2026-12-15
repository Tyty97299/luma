import Foundation
#if canImport(CoreImage)
import CoreImage
import CoreGraphics

/// The colour stages the engine runs through CoreImage.
///
/// Kept in `LumaMath` so the picture bench calls the same code the engine
/// calls: the same filter chain, the same keys and the same order. The file
/// compiles to nothing on platforms without CoreImage, so `swift test` stays
/// portable.
enum PhotoLook {
    /// The engine's CoreImage working space: linear Display P3. The tone-map
    /// output is display encoded but still tagged with this space, so the look
    /// filters see the encoded values.
    static let linearSpace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        ?? CGColorSpaceCreateDeviceRGB()

    /// Manual white balance: a diagonal `CIColorMatrix` of the gains from
    /// `ColorScience.whiteBalanceGains(kelvin:)`. The engine applies it to the
    /// linear scene before tone mapping.
    static func applyWhiteBalance(_ image: CIImage, kelvin: Double) -> CIImage {
        let gains = ColorScience.whiteBalanceGains(kelvin: kelvin)
        let filter = CIFilter(name: "CIColorMatrix")
        filter?.setValue(image, forKey: kCIInputImageKey)
        filter?.setValue(CIVector(x: gains.red, y: 0, z: 0, w: 0), forKey: "inputRVector")
        filter?.setValue(CIVector(x: 0, y: gains.green, z: 0, w: 0), forKey: "inputGVector")
        filter?.setValue(CIVector(x: 0, y: 0, z: gains.blue, w: 0), forKey: "inputBVector")
        return filter?.outputImage ?? image
    }

    /// The look after tone mapping and detail: saturation, warmth and vignette.
    static func applyLook(_ image: CIImage, look: Look) -> CIImage {
        var result = image
        if look.isMonochrome {
            result = result.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        } else {
            result = result.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: look.saturation,
                kCIInputContrastKey: 1.0,
                kCIInputBrightnessKey: 0.0
            ])
            if look.warmth != 0 {
                result = result.applyingFilter("CITemperatureAndTint", parameters: [
                    "inputNeutral": CIVector(x: 6500, y: 0),
                    "inputTargetNeutral": CIVector(x: 6500 + look.warmth, y: 0)
                ])
            }
            if look == .standard || look == .vivid || look == .warm {
                result = result.applyingFilter("CIVignette", parameters: [
                    kCIInputIntensityKey: 0.22,
                    kCIInputRadiusKey: 1.9
                ])
            }
        }
        return result
    }
}
#endif
