import Foundation

/// A linear-light RGB pixel, the same type the kernels use.
typealias Pixel = SIMD3<Float>

/// A small synthetic frame: width x height linear RGB pixels.
struct Plane {
    var width: Int
    var height: Int
    var pixels: [Pixel]

    init(width: Int, height: Int, pixels: [Pixel]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    init(width: Int, height: Int, fill: (Int, Int) -> Pixel) {
        var values: [Pixel] = []
        values.reserveCapacity(width * height)
        for y in 0..<height {
            for x in 0..<width {
                values.append(fill(x, y))
            }
        }
        self.init(width: width, height: height, pixels: values)
    }

    static func flat(width: Int, height: Int, _ value: Pixel) -> Plane {
        Plane(width: width, height: height, pixels: [Pixel](repeating: value, count: width * height))
    }
}

/// Deterministic noise, so the same bytes are measured on every run.
struct PictureRng {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    /// Uniform in (0, 1).
    mutating func uniform() -> Double {
        let value = Double(next() >> 11) / Double(1 << 53)
        return value <= 0 ? 1e-12 : value
    }

    /// Standard normal, Box-Muller.
    mutating func gaussian() -> Double {
        let u1 = uniform()
        let u2 = uniform()
        return (-2 * log(u1)).squareRoot() * cos(2 * Double.pi * u2)
    }
}

/// Rec. 709 luma, the same weights the shaders use.
func luma(_ pixel: Pixel) -> Float {
    0.2126 * pixel.x + 0.7152 * pixel.y + 0.0722 * pixel.z
}

/// Mean and standard deviation, averaged over the three channels.
func channelStats(_ plane: Plane) -> (mean: Float, sigma: Float) {
    let count = plane.pixels.count
    guard count > 0 else { return (0, 0) }
    var sum = Pixel.zero
    for pixel in plane.pixels { sum += pixel }
    let mean = sum / Float(count)
    var variance = Pixel.zero
    for pixel in plane.pixels {
        let delta = pixel - mean
        variance += delta * delta
    }
    variance /= Float(count)
    let meanOfChannels = (mean.x + mean.y + mean.z) / 3
    let varianceOfChannels = (variance.x + variance.y + variance.z) / 3
    return (meanOfChannels, varianceOfChannels.squareRoot())
}

/// Mean squared difference between neighbours in luma. Zero for a flat frame;
/// high for a checkerboard or an edge.
func highFrequencyEnergy(_ plane: Plane) -> Float {
    guard plane.width > 1, plane.height > 1 else { return 0 }
    var total: Float = 0
    var count = 0
    for y in 0..<plane.height {
        for x in 0..<plane.width {
            let here = luma(plane.pixels[y * plane.width + x])
            if x + 1 < plane.width {
                let delta = luma(plane.pixels[y * plane.width + x + 1]) - here
                total += delta * delta
                count += 1
            }
            if y + 1 < plane.height {
                let delta = luma(plane.pixels[(y + 1) * plane.width + x]) - here
                total += delta * delta
                count += 1
            }
        }
    }
    return count > 0 ? total / Float(count) : 0
}

/// Separable Gaussian blur with clamped edges. Stands in for the engine's
/// CIGaussianBlur inputs (radii 0.8 and 3.0) without needing CoreImage.
func gaussianBlur(_ plane: Plane, sigma: Float) -> Plane {
    guard sigma > 0.01, plane.width > 1, plane.height > 1 else { return plane }
    let radius = max(1, Int((sigma * 3).rounded()))
    var weights = [Float](repeating: 0, count: radius * 2 + 1)
    var total = 0.0
    let sigmaSquared = 2 * Double(sigma) * Double(sigma)
    for offset in -radius...radius {
        let weight = exp(-Double(offset * offset) / sigmaSquared)
        weights[offset + radius] = Float(weight)
        total += weight
    }
    for index in weights.indices {
        weights[index] = Float(Double(weights[index]) / total)
    }

    var horizontal = [Pixel](repeating: .zero, count: plane.width * plane.height)
    for y in 0..<plane.height {
        for x in 0..<plane.width {
            var sum = Pixel.zero
            for offset in -radius...radius {
                let sx = min(max(x + offset, 0), plane.width - 1)
                sum += plane.pixels[y * plane.width + sx] * weights[offset + radius]
            }
            horizontal[y * plane.width + x] = sum
        }
    }
    var output = [Pixel](repeating: .zero, count: plane.width * plane.height)
    for y in 0..<plane.height {
        for x in 0..<plane.width {
            var sum = Pixel.zero
            for offset in -radius...radius {
                let sy = min(max(y + offset, 0), plane.height - 1)
                sum += horizontal[sy * plane.width + x] * weights[offset + radius]
            }
            output[y * plane.width + x] = sum
        }
    }
    return Plane(width: plane.width, height: plane.height, pixels: output)
}
