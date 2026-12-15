import CoreImage
import Foundation

/// Scores how sharp a frame is, so a burst can keep the best one.
///
/// The score is the variance of a Laplacian on the 512-pixel luminance plane
/// (the same `FrameAligner.lumaPlane` the aligner uses). It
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
        return SharpnessMath.laplacianVariance(plane.values, width: plane.width, height: plane.height)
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
