import CoreImage
import Foundation

/// Finds how far a frame moved, so a bracket can be merged without doubling edges.
///
/// A coarse translation search on normalised luminance. It runs on the CPU
/// because a 192-pixel plane is a few milliseconds of work; the warp that applies
/// the result is a GPU transform. Rotation is not estimated: the bracket is shot
/// with a locked lens and a locked white balance, and a steady hold is assumed.
struct FrameAligner {
    struct Shift {
        var dx: Double
        var dy: Double
        var confidence: Double
    }

    struct Plane {
        var values: [Float]
        var width: Int
        var height: Int
    }

    static let planeSize = 192

    static func lumaPlane(from image: CIImage, context: CIContext, size: Int = planeSize) -> Plane? {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let scale = CGFloat(size) / max(extent.width, extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let width = max(8, Int(scaled.extent.width.rounded(.down)))
        let height = max(8, Int(scaled.extent.height.rounded(.down)))
        var bytes = [UInt8](repeating: 0, count: width * height)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let moved = scaled.transformed(by: CGAffineTransform(translationX: -scaled.extent.origin.x,
                                                             y: -scaled.extent.origin.y))
        context.render(moved,
                       toBitmap: &bytes,
                       rowBytes: width,
                       bounds: bounds,
                       format: .L8,
                       colorSpace: CGColorSpaceCreateDeviceGray())
        return Plane(values: bytes.map { Float($0) / 255 }, width: width, height: height)
    }

    static func estimateShift(reference: Plane, target: Plane, searchRadius: Int = 14) -> Shift {
        let width = reference.width
        let height = reference.height
        guard reference.values.count == target.values.count,
              reference.values.count == width * height,
              width > searchRadius * 3, height > searchRadius * 3 else {
            return Shift(dx: 0, dy: 0, confidence: 0)
        }
        let refNormalised = normalise(reference.values)
        let targetNormalised = normalise(target.values)

        var best = (dx: 0, dy: 0, cost: Float.greatestFiniteMagnitude)
        for dy in -searchRadius...searchRadius {
            for dx in -searchRadius...searchRadius {
                let cost = sad(reference: refNormalised,
                               target: targetNormalised,
                               width: width,
                               height: height,
                               dx: dx,
                               dy: dy)
                if cost < best.cost {
                    best = (dx, dy, cost)
                }
            }
        }

        let normalisedCost = best.cost / Float(max(1, (width - 2 * searchRadius) * (height - 2 * searchRadius)))
        let confidence = max(0, min(1, 1 - Double(normalisedCost) * 12))
        return Shift(dx: Double(best.dx), dy: Double(best.dy), confidence: confidence)
    }

    private static func normalise(_ plane: [Float]) -> [Float] {
        let count = Float(plane.count)
        let mean = plane.reduce(0, +) / count
        var variance: Float = 0
        for value in plane {
            let delta = value - mean
            variance += delta * delta
        }
        let deviation = sqrt(max(variance / count, 1e-5))
        return plane.map { ($0 - mean) / deviation }
    }

    private static func sad(reference: [Float], target: [Float], width: Int, height: Int, dx: Int, dy: Int) -> Float {
        let margin = 18
        var total: Float = 0
        var samples: Float = 0
        var y = margin
        while y < height - margin {
            var x = margin
            while x < width - margin {
                let index = y * width + x
                let otherX = x + dx
                let otherY = y + dy
                if otherX >= 0, otherX < width, otherY >= 0, otherY < height {
                    total += abs(reference[index] - target[otherY * width + otherX])
                    samples += 1
                }
                x += 2
            }
            y += 2
        }
        return samples > 0 ? total / samples : .greatestFiniteMagnitude
    }
}
