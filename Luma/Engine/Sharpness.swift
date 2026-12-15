import CoreImage
import Foundation

/// Scores how sharp a frame is, so a burst can keep the best one.
///
/// The score is the variance of a Laplacian on a 192-pixel luminance plane. It
/// is the same measure the Compare screen reports, so the number the picker uses
/// and the number the user sees mean the same thing.
enum Sharpness {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func score(url: URL) -> Double {
        guard let developed = RawDeveloper.develop(url: url, options: .init()) else { return 0 }
        return score(image: developed.image)
    }

    static func score(image: CIImage) -> Double {
        guard let plane = FrameAligner.lumaPlane(from: image, context: context) else { return 0 }
        let width = plane.width
        let height = plane.height
        guard width > 2, height > 2 else { return 0 }

        var total = 0.0
        var totalSquared = 0.0
        var count = 0.0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let index = y * width + x
                let value = 4 * plane.values[index]
                    - plane.values[index - 1]
                    - plane.values[index + 1]
                    - plane.values[index - width]
                    - plane.values[index + width]
                total += Double(value)
                totalSquared += Double(value * value)
                count += 1
            }
        }
        guard count > 0 else { return 0 }
        let mean = total / count
        return max(0, totalSquared / count - mean * mean)
    }

    /// The index of the sharpest frame in a bundle.
    static func bestIndex(in bundle: CaptureBundle) -> Int {
        guard bundle.frames.count > 1 else { return 0 }
        var best = 0
        var bestScore = -1.0
        for (index, frame) in bundle.frames.enumerated() {
            let score = score(url: frame.url)
            if score > bestScore {
                bestScore = score
                best = index
            }
        }
        return best
    }
}
