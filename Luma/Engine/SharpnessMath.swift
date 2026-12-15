import Foundation

/// The sharpness score, on its own so it can be checked without a camera.
///
/// The score is the variance of a 4-neighbour Laplacian on a luminance plane.
/// A sharp frame has strong second derivatives at its edges, so it scores high.
/// A soft frame has small ones, so it scores low.
enum SharpnessMath {
    static func laplacianVariance(_ values: [Float], width: Int, height: Int) -> Double {
        guard width > 2, height > 2, values.count >= width * height else { return 0 }
        var total = 0.0
        var totalSquared = 0.0
        var count = 0.0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let index = y * width + x
                let value = 4 * values[index]
                    - values[index - 1]
                    - values[index + 1]
                    - values[index - width]
                    - values[index + width]
                total += Double(value)
                totalSquared += Double(value * value)
                count += 1
            }
        }
        guard count > 0 else { return 0 }
        let mean = total / count
        return max(0, totalSquared / count - mean * mean)
    }
}
