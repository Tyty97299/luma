import Foundation
#if canImport(CoreImage)
import CoreImage
import CoreGraphics
import os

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

    /// The look after tone mapping and detail: saturation, warmth, a smooth
    /// gamut fit and the vignette.
    ///
    /// Saturation and warmth run through a 32-cube `CIColorCube` instead of
    /// `CIColorControls` + `CITemperatureAndTint`: those filters pushed a
    /// saturated highlight channel above 1.0 and a warm white above 1.0, which
    /// clipped at encode. The cube keeps the same luma, compresses only the
    /// chroma that would leave [0, 1], maps black to black and never leaves
    /// the range. `CIVignette` only multiplies by a value at or below 1.
    static func applyLook(_ image: CIImage, look: Look) -> CIImage {
        let size = 32
        var result = image.applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": size,
            "inputCubeData": cubeData(for: look, size: size)
        ])
        if look == .standard || look == .vivid || look == .warm {
            result = result.applyingFilter("CIVignette", parameters: [
                kCIInputIntensityKey: 0.22,
                kCIInputRadiusKey: 1.9
            ])
        }
        return result
    }

    // MARK: - Look cube

    private static let cubes = OSAllocatedUnfairLock(initialState: [String: Data]())

    /// RGB multipliers for the look's warmth, normalised so the largest is 1:
    /// white (1, 1, 1) moves toward the warmer light without passing 1.0.
    private static func warmthGains(_ look: Look) -> (Double, Double, Double) {
        guard look.warmth != 0 else { return (1, 1, 1) }
        let from = ColorScience.blackbodyP3(ColorScience.referenceKelvin)
        let to = ColorScience.blackbodyP3(ColorScience.referenceKelvin + look.warmth)
        let red = from.r / to.r
        let blue = from.b / to.b
        let largest = max(red, max(1.0, blue))
        return (red / largest, 1 / largest, blue / largest)
    }

    /// One colour through the look: luma-preserving saturation, warmth, and a
    /// chroma compression toward the pixel's luma that fits [0, 1].
    private static func map(r: Double, g: Double, b: Double, look: Look,
                            warmth: (Double, Double, Double)) -> (Double, Double, Double) {
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
        if look.isMonochrome { return (y, y, y) }
        let s = look.saturation
        var rr = (y + s * (r - y)) * warmth.0
        var gg = (y + s * (g - y)) * warmth.1
        var bb = (y + s * (b - y)) * warmth.2
        let pivot = 0.2126 * rr + 0.7152 * gg + 0.0722 * bb
        let hi = max(rr, max(gg, bb))
        let lo = min(rr, min(gg, bb))
        var k = 1.0
        if hi > 1, hi > pivot { k = min(k, (1 - pivot) / (hi - pivot)) }
        if lo < 0, pivot > lo { k = min(k, pivot / (pivot - lo)) }
        k = max(k, 0)
        rr = pivot + k * (rr - pivot)
        gg = pivot + k * (gg - pivot)
        bb = pivot + k * (bb - pivot)
        return (min(max(rr, 0), 1), min(max(gg, 0), 1), min(max(bb, 0), 1))
    }

    /// RGBA float cube data, red varying fastest, corners at exact 0 and 1 so
    /// black stays black and white stays white.
    private static func cubeData(for look: Look, size: Int) -> Data {
        cubes.withLock { cache in
            if let cached = cache[look.rawValue] { return cached }
            let warmth = warmthGains(look)
            let denominator = Double(size - 1)
            var values = [Float]()
            values.reserveCapacity(size * size * size * 4)
            for blue in 0..<size {
                let b = Double(blue) / denominator
                for green in 0..<size {
                    let g = Double(green) / denominator
                    for red in 0..<size {
                        let r = Double(red) / denominator
                        let mapped = map(r: r, g: g, b: b, look: look, warmth: warmth)
                        values.append(Float(mapped.0))
                        values.append(Float(mapped.1))
                        values.append(Float(mapped.2))
                        values.append(1)
                    }
                }
            }
            let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
            cache[look.rawValue] = data
            return data
        }
    }
}
#endif
