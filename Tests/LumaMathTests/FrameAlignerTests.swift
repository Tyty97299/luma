import XCTest
@testable import LumaMath

/// Pure plane tests for the frame aligner: synthetic motion in full-resolution
/// pixels, mapped onto the plane the aligner sees.
final class FrameAlignerTests: XCTestCase {
    struct Motion {
        var name: String
        var shiftX: Double
        var shiftY: Double
        var rotationDegrees: Double
        var fullPixelsPerPlanePixel: Double
    }

    let width = 512
    let height = 384

    private struct Generator {
        var state: UInt64
        mutating func next() -> Double {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Double(state & 0xFFFF) / 65535.0
        }
    }

    /// Deterministic textured scene, continuous in plane coordinates. Values
    /// stay inside 0.15...0.85 so an exposure change does not clip much.
    private func scene(_ x: Double, _ y: Double) -> Double {
        let u = x / Double(width)
        let v = y / Double(height)
        var value = 0.50
        value += 0.16 * sin(2 * .pi * (u * 11 + v * 3) + 0.4)
        value += 0.10 * sin(2 * .pi * (u * 5 - v * 9) + 1.7)
        value += 0.08 * sin(2 * .pi * (u * 23 + v * 17) + 2.9)
        value += 0.06 * sin(2 * .pi * (u * 37 - v * 29) + 0.8)
        value += 0.05 * sin(2 * .pi * (u * 53 + v * 47) + 1.2)
        // A few soft patches break up any pure wave symmetry.
        value += 0.10 * exp(-(pow((u - 0.31) * 6, 2) + pow((v - 0.42) * 6, 2)))
        value -= 0.10 * exp(-(pow((u - 0.68) * 5, 2) + pow((v - 0.61) * 5, 2)))
        return value
    }

    /// Frame seen with content moved by `motion`, scaled by `exposure`, plus
    /// independent noise, quantised to 8 bits like a luma plane.
    private func frame(motion: Motion, exposure: Double, noise: Double, seed: UInt64) -> FrameAligner.Plane {
        let cx = Double(width) * 0.5
        let cy = Double(height) * 0.5
        let dx = motion.shiftX / motion.fullPixelsPerPlanePixel
        let dy = motion.shiftY / motion.fullPixelsPerPlanePixel
        let angle = motion.rotationDegrees * .pi / 180
        let cosine = cos(angle)
        let sine = sin(angle)
        var generator = Generator(state: seed)
        var values = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let u = Double(x) - cx - dx
                let v = Double(y) - cy - dy
                let rx = cx + cosine * u + sine * v
                let ry = cy - sine * u + cosine * v
                let base = scene(rx, ry) * exposure
                let grain = (generator.next() + generator.next() + generator.next() + generator.next() - 2) * noise
                let clipped = min(1, max(0, base + grain))
                values[y * width + x] = Float((clipped * 255).rounded() / 255)
            }
        }
        return FrameAligner.Plane(values: values, width: width, height: height)
    }

    func testKnownShiftsAndRotationsAreRecovered() {
        let cases: [Motion] = [
            Motion(name: "shift 1 px", shiftX: 1, shiftY: 0, rotationDegrees: 0, fullPixelsPerPlanePixel: 7.875),
            Motion(name: "shift 4 px", shiftX: 4, shiftY: 0, rotationDegrees: 0, fullPixelsPerPlanePixel: 7.875),
            Motion(name: "shift 12 px", shiftX: 12, shiftY: 0, rotationDegrees: 0, fullPixelsPerPlanePixel: 7.875),
            Motion(name: "rotation 0.2 deg", shiftX: 0, shiftY: 0, rotationDegrees: 0.2, fullPixelsPerPlanePixel: 7.875),
            Motion(name: "rotation 1 deg", shiftX: 0, shiftY: 0, rotationDegrees: 1.0, fullPixelsPerPlanePixel: 7.875),
            Motion(name: "shift 6 px + 0.6 deg", shiftX: 6, shiftY: 3, rotationDegrees: 0.6, fullPixelsPerPlanePixel: 7.875),
            Motion(name: "48 MP, 12 px + 0.8 deg", shiftX: 12, shiftY: 5, rotationDegrees: 0.8, fullPixelsPerPlanePixel: 15.625)
        ]
        let reference = frame(motion: Motion(name: "ref", shiftX: 0, shiftY: 0, rotationDegrees: 0,
                                             fullPixelsPerPlanePixel: 7.875),
                              exposure: 1.0, noise: 0.025, seed: 0x1234567)
        for (index, motion) in cases.enumerated() {
            let target = frame(motion: motion, exposure: 0.78, noise: 0.025, seed: 0xABCDEF + UInt64(index * 97))
            let estimate = FrameAligner.estimateTransform(reference: reference, target: target)
            let trueDx = motion.shiftX / motion.fullPixelsPerPlanePixel
            let trueDy = motion.shiftY / motion.fullPixelsPerPlanePixel
            let residual = hypot(estimate.dx - trueDx, estimate.dy - trueDy) * motion.fullPixelsPerPlanePixel
            let turnError = abs(estimate.rotationDegrees - motion.rotationDegrees)
            XCTAssertLessThan(residual, 0.25, motion.name)
            XCTAssertLessThan(turnError, 0.02, motion.name)
            XCTAssertGreaterThan(estimate.confidence, 0.5, motion.name)
        }
    }

    func testUnrelatedFrameIsRejected() {
        let reference = frame(motion: Motion(name: "ref", shiftX: 0, shiftY: 0, rotationDegrees: 0,
                                             fullPixelsPerPlanePixel: 7.875),
                              exposure: 1.0, noise: 0.02, seed: 11)
        var generator = Generator(state: 0xDEADBEEF)
        var noise = [Float](repeating: 0, count: width * height)
        for index in noise.indices {
            noise[index] = Float(generator.next())
        }
        let unrelated = FrameAligner.Plane(values: noise, width: width, height: height)
        let estimate = FrameAligner.estimateTransform(reference: reference, target: unrelated)
        XCTAssertLessThan(estimate.confidence, 0.15)
    }
}
