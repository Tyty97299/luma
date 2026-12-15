import XCTest
import Foundation
#if canImport(CoreImage)
import CoreImage
import CoreGraphics
#endif
@testable import LumaMath

/// Frame alignment bench on synthetic frames with known motion.
///
/// Three frames per case (a reference and two frames moved by +motion and
/// -motion) carry independent noise and different exposures. The aligner sees
/// the same 512-pixel-wide luma plane the engine gives it. All motion is stated
/// in full-resolution pixels: a 12 MP frame (4032x3024) maps one plane pixel to
/// 7.875 full pixels, and a 48 MP frame (8000x6000) maps one plane pixel to
/// 15.625 full pixels.
final class EngineAlignmentPictureTests: XCTestCase {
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

    /// Textured continuous scene in plane coordinates, kept inside 0.15...0.85
    /// so different exposures do not clip most highlights.
    private func scene(_ x: Double, _ y: Double) -> Double {
        let u = x / Double(width)
        let v = y / Double(height)
        var value = 0.50
        value += 0.16 * sin(2 * .pi * (u * 11 + v * 3) + 0.4)
        value += 0.10 * sin(2 * .pi * (u * 5 - v * 9) + 1.7)
        value += 0.08 * sin(2 * .pi * (u * 23 + v * 17) + 2.9)
        value += 0.06 * sin(2 * .pi * (u * 37 - v * 29) + 0.8)
        value += 0.05 * sin(2 * .pi * (u * 53 + v * 47) + 1.2)
        value += 0.10 * exp(-(pow((u - 0.31) * 6, 2) + pow((v - 0.42) * 6, 2)))
        value -= 0.10 * exp(-(pow((u - 0.68) * 5, 2) + pow((v - 0.61) * 5, 2)))
        return value
    }

    private func makeFrame(motion: Motion, exposure: Double, noise: Double, seed: UInt64) -> FrameAligner.Plane {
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

    /// Catmull-Rom bicubic sample of a plane at reference coordinates after
    /// undoing a transform (the same warp convention FrameAligner documents).
    /// Cubic sampling keeps the resampling from softening the test pattern, so
    /// sharpness compares alignment, not interpolation blur.
    private func warpedValues(_ plane: FrameAligner.Plane,
                              dx: Double, dy: Double, rotationDegrees: Double) -> [Float] {
        let cx = Double(width) * 0.5
        let cy = Double(height) * 0.5
        let angle = rotationDegrees * .pi / 180
        let cosine = cos(angle)
        let sine = sin(angle)
        func weight(_ f: Float) -> (Float, Float, Float, Float) {
            let f2 = f * f
            let f3 = f2 * f
            return (-0.5 * f3 + f2 - 0.5 * f,
                    1.5 * f3 - 2.5 * f2 + 1,
                    -1.5 * f3 + 2 * f2 + 0.5 * f,
                    0.5 * f3 - 0.5 * f2)
        }
        func clamp(_ value: Int, _ limit: Int) -> Int { min(max(value, 0), limit - 1) }
        func pixel(_ x: Int, _ y: Int) -> Float {
            plane.values[clamp(y, height) * width + clamp(x, width)]
        }
        var out = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            let ry = Double(y) - cy
            for x in 0..<width {
                let rx = Double(x) - cx
                let u = cx + dx + cosine * rx - sine * ry
                let v = cy + dy + sine * rx + cosine * ry
                let x0 = Int(floor(u))
                let y0 = Int(floor(v))
                let fx = Float(u - Double(x0))
                let fy = Float(v - Double(y0))
                let wx = weight(fx)
                let wy = weight(fy)
                var rows = [Float](repeating: 0, count: 4)
                for row in 0..<4 {
                    let py = y0 - 1 + row
                    rows[row] = wx.0 * pixel(x0 - 1, py) + wx.1 * pixel(x0, py)
                        + wx.2 * pixel(x0 + 1, py) + wx.3 * pixel(x0 + 2, py)
                }
                out[y * width + x] = wy.0 * rows[0] + wy.1 * rows[1] + wy.2 * rows[2] + wy.3 * rows[3]
            }
        }
        return out
    }

    private func laplacian(_ values: [Float], cropWidth: Int, cropHeight: Int) -> [Float] {
        var out = [Float](repeating: 0, count: cropWidth * cropHeight)
        for y in 1..<(cropHeight - 1) {
            for x in 1..<(cropWidth - 1) {
                let index = y * cropWidth + x
                out[index] = 4 * values[index] - values[index - 1] - values[index + 1]
                    - values[index - cropWidth] - values[index + cropWidth]
            }
        }
        return out
    }

    /// Merges the reference and the two aligned frames as exposure-normalised
    /// radiance. Returns the Laplacian variance of the central crop (a sharpness
    /// score) and the correlation of its Laplacian with the noise-free scene
    /// (detail fidelity: ghosting can inflate variance with false edges, but it
    /// lowers this correlation).
    private func mergedMetrics(reference: FrameAligner.Plane,
                               first: [Float],
                               second: [Float]) -> (sharpness: Double, detail: Double) {
        let margin = 24
        let cropWidth = width - 2 * margin
        let cropHeight = height - 2 * margin
        var merged = [Float](repeating: 0, count: cropWidth * cropHeight)
        var truth = [Float](repeating: 0, count: cropWidth * cropHeight)
        for y in 0..<cropHeight {
            let sy = y + margin
            for x in 0..<cropWidth {
                let sx = x + margin
                let index = sy * width + sx
                // Exposures: reference 1.0, first 0.78, second 1.22.
                merged[y * cropWidth + x] = (reference.values[index]
                                             + first[index] / 0.78
                                             + second[index] / 1.22) / 3
                truth[y * cropWidth + x] = Float(scene(Double(sx), Double(sy)))
            }
        }
        let sharpness = SharpnessMath.laplacianVariance(merged, width: cropWidth, height: cropHeight)
        let lm = laplacian(merged, cropWidth: cropWidth, cropHeight: cropHeight)
        let lt = laplacian(truth, cropWidth: cropWidth, cropHeight: cropHeight)
        var dot = 0.0
        var na = 0.0
        var nb = 0.0
        for index in lm.indices {
            dot += Double(lm[index]) * Double(lt[index])
            na += Double(lm[index]) * Double(lm[index])
            nb += Double(lt[index]) * Double(lt[index])
        }
        let detail = dot / sqrt(max(na * nb, 1e-18))
        return (sharpness, detail)
    }

    func testKnownMotionAlignmentAndSharpness() {
        let scale12 = 4032.0 / Double(width)       // 7.875
        let scale48 = 8000.0 / Double(width)       // 15.625
        let cases: [Motion] = [
            Motion(name: "shift 1 px", shiftX: 1, shiftY: 0, rotationDegrees: 0, fullPixelsPerPlanePixel: scale12),
            Motion(name: "shift 4 px", shiftX: 4, shiftY: 0, rotationDegrees: 0, fullPixelsPerPlanePixel: scale12),
            Motion(name: "shift 12 px", shiftX: 12, shiftY: 0, rotationDegrees: 0, fullPixelsPerPlanePixel: scale12),
            Motion(name: "rotation 0.2 deg", shiftX: 0, shiftY: 0, rotationDegrees: 0.2, fullPixelsPerPlanePixel: scale12),
            Motion(name: "rotation 1 deg", shiftX: 0, shiftY: 0, rotationDegrees: 1.0, fullPixelsPerPlanePixel: scale12),
            Motion(name: "shift 6 px + 0.6 deg", shiftX: 6, shiftY: 3, rotationDegrees: 0.6, fullPixelsPerPlanePixel: scale12),
            Motion(name: "48 MP: 12 px + 0.8 deg", shiftX: 12, shiftY: 5, rotationDegrees: 0.8, fullPixelsPerPlanePixel: scale48)
        ]
        let rest = Motion(name: "reference", shiftX: 0, shiftY: 0, rotationDegrees: 0, fullPixelsPerPlanePixel: scale12)
        var table = """
        | case | scale (px/plane px) | residual shift (px) | residual rotation (deg) | sharpness aligned | sharpness perfect | sharpness no-align | aligned / perfect | no-align / perfect | detail aligned | detail perfect | detail no-align |
        | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
        """
        var allPass = true
        for (index, motion) in cases.enumerated() {
            let reference = makeFrame(motion: rest, exposure: 1.0, noise: 0.02, seed: 0x1000 + UInt64(index) * 13)
            let second = makeFrame(motion: motion, exposure: 0.78, noise: 0.02, seed: 0x2000 + UInt64(index) * 17)
            let thirdMotion = Motion(name: "opposite", shiftX: -motion.shiftX, shiftY: -motion.shiftY,
                                     rotationDegrees: -motion.rotationDegrees,
                                     fullPixelsPerPlanePixel: motion.fullPixelsPerPlanePixel)
            let third = makeFrame(motion: thirdMotion, exposure: 1.22, noise: 0.02, seed: 0x3000 + UInt64(index) * 19)

            let estimateSecond = FrameAligner.estimateTransform(reference: reference, target: second)
            let estimateThird = FrameAligner.estimateTransform(reference: reference, target: third)
            let trueDx = motion.shiftX / motion.fullPixelsPerPlanePixel
            let trueDy = motion.shiftY / motion.fullPixelsPerPlanePixel
            let trueSecondRot = motion.rotationDegrees
            let scale = motion.fullPixelsPerPlanePixel

            let residualSecond = hypot(estimateSecond.dx - trueDx, estimateSecond.dy - trueDy) * scale
            let residualThird = hypot(estimateThird.dx + trueDx, estimateThird.dy + trueDy) * scale
            let turnSecond = abs(estimateSecond.rotationDegrees - trueSecondRot)
            let turnThird = abs(estimateThird.rotationDegrees + trueSecondRot)
            let residualShift = max(residualSecond, residualThird)
            let residualTurn = max(turnSecond, turnThird)

            let alignedFirst = warpedValues(second, dx: estimateSecond.dx, dy: estimateSecond.dy,
                                            rotationDegrees: estimateSecond.rotationDegrees)
            let alignedSecond = warpedValues(third, dx: estimateThird.dx, dy: estimateThird.dy,
                                             rotationDegrees: estimateThird.rotationDegrees)
            let perfectFirst = warpedValues(second, dx: trueDx, dy: trueDy, rotationDegrees: trueSecondRot)
            let perfectSecond = warpedValues(third, dx: -trueDx, dy: -trueDy, rotationDegrees: -trueSecondRot)
            let noAlignFirst = second.values
            let noAlignSecond = third.values

            let aligned = mergedMetrics(reference: reference, first: alignedFirst, second: alignedSecond)
            let perfect = mergedMetrics(reference: reference, first: perfectFirst, second: perfectSecond)
            let noAlign = mergedMetrics(reference: reference, first: noAlignFirst, second: noAlignSecond)
            let alignedSharp = aligned.sharpness
            let perfectSharp = perfect.sharpness
            let noAlignSharp = noAlign.sharpness
            let alignedRatio = perfectSharp > 0 ? alignedSharp / perfectSharp * 100 : 0
            let noAlignRatio = perfectSharp > 0 ? noAlignSharp / perfectSharp * 100 : 0

            table += String(format: "\n| %@ | %.3f | %.3f | %.4f | %.5f | %.5f | %.5f | %.1f%% | %.1f%% | %.4f | %.4f | %.4f |",
                            motion.name, scale, residualShift, residualTurn,
                            alignedSharp, perfectSharp, noAlignSharp, alignedRatio, noAlignRatio,
                            aligned.detail, perfect.detail, noAlign.detail)

            let shiftLimit = scale > 10 ? 0.5 : 0.25
            let shiftOK = residualShift <= shiftLimit
            let turnOK = residualTurn <= 0.02
            let sharpOK = alignedRatio >= 98
            let detailOK = aligned.detail > noAlign.detail
            if !(shiftOK && turnOK && sharpOK && detailOK) { allPass = false }
            XCTAssertLessThanOrEqual(residualShift, shiftLimit, "\(motion.name): residual shift")
            XCTAssertLessThanOrEqual(residualTurn, 0.02, "\(motion.name): residual rotation")
            XCTAssertGreaterThanOrEqual(alignedRatio, 98, "\(motion.name): aligned sharpness vs perfect")
            XCTAssertGreaterThan(aligned.detail, noAlign.detail, "\(motion.name): aligned detail fidelity vs no alignment")
            XCTAssertGreaterThan(estimateSecond.confidence, 0.5, "\(motion.name): confidence")
            XCTAssertGreaterThan(estimateThird.confidence, 0.5, "\(motion.name): confidence")
        }
        table += "\n\nverdict: \(allPass ? "pass" : "fail") (residual shift <= 0.25 px at 12 MP and <= 0.5 px at 48 MP, residual rotation <= 0.02 deg, aligned sharpness >= 98% of perfect, aligned detail fidelity > no alignment)"
        table += "\n\nExposure-normalised radiance merge of a reference and two frames moved by +motion and -motion; sharpness is the Laplacian variance of the central 464x336 luma-plane crop. The 12 MP plane is 512x384 over 4032x3024 (7.875 full pixels per plane pixel); the 48 MP case is 512x384 over 8000x6000 (15.625). The 48 MP case is measured on this alignment plane, not on a full 48 MP texture."
        PictureReport.section("Frame alignment", table)
    }

    func testGyroPickerDropsFastFramesAndKeepsReference() {
        struct FakeFrame {
            var id: Int
            var motionScore: Double
        }
        // Invented rotation rates in degrees per second. The reference frame
        // itself is above the 12 deg/s limit and must stay; one other frame is
        // above it and must go; the rest are below it and must stay.
        let frames = [
            FakeFrame(id: 0, motionScore: 2.0),
            FakeFrame(id: 1, motionScore: 14.0),
            FakeFrame(id: 2, motionScore: 13.5),
            FakeFrame(id: 3, motionScore: 0.5)
        ]
        let selection = MotionPicker.select(frames, referenceIndex: 1) { $0.motionScore }
        XCTAssertEqual(selection.droppedIndices, [2])
        XCTAssertEqual(selection.frames.map(\.id), [0, 1, 3])
        XCTAssertEqual(selection.referenceIndex, 1)
        XCTAssertEqual(selection.frames[selection.referenceIndex].id, 1)

        // Each kept frame carries one invented rate and one invented motion.
        // The aligner must recover all three motions, including the reference
        // frame whose rate (14 deg/s) was above the drop limit.
        let kept = [
            (id: 0, rate: 2.0, shiftX: 2.0, shiftY: 1.0, rotation: 0.2),
            (id: 1, rate: 14.0, shiftX: 3.0, shiftY: 2.0, rotation: 0.7),
            (id: 3, rate: 0.5, shiftX: 1.0, shiftY: 3.0, rotation: 1.0)
        ]
        let rest = Motion(name: "ref", shiftX: 0, shiftY: 0, rotationDegrees: 0, fullPixelsPerPlanePixel: 7.875)
        let base = makeFrame(motion: rest, exposure: 1.0, noise: 0.015, seed: 0x9000)
        var text = "Invented rates (deg/s): \(frames.map { String(format: "%.1f", $0.motionScore) }). Reference index 1 (14.0 deg/s) was kept; dropped original indices: \(selection.droppedIndices). Kept ids: \(selection.frames.map(\.id)).\n\n"
        text += "| kept frame id | rate (deg/s) | true rotation (deg) | aligner rotation (deg) | rotation error (deg) | residual shift (px) |\n| --- | --- | --- | --- | --- | --- |\n"
        for item in kept {
            XCTAssertTrue(selection.frames.contains { $0.id == item.id })
            let moved = Motion(name: "kept", shiftX: item.shiftX, shiftY: item.shiftY,
                               rotationDegrees: item.rotation, fullPixelsPerPlanePixel: 7.875)
            let target = makeFrame(motion: moved, exposure: 0.85, noise: 0.015, seed: 0xA000 + UInt64(item.id))
            let estimate = FrameAligner.estimateTransform(reference: base, target: target)
            let trueDx = moved.shiftX / moved.fullPixelsPerPlanePixel
            let trueDy = moved.shiftY / moved.fullPixelsPerPlanePixel
            let residual = hypot(estimate.dx - trueDx, estimate.dy - trueDy) * moved.fullPixelsPerPlanePixel
            let turnError = abs(estimate.rotationDegrees - item.rotation)
            text += String(format: "| %d | %.1f | %.1f | %.3f | %.4f | %.3f |\n", item.id, item.rate,
                           item.rotation, estimate.rotationDegrees, turnError, residual)
            XCTAssertEqual(selection.frames[selection.referenceIndex].id, 1)
            XCTAssertLessThan(turnError, 0.02, "kept frame \(item.id)")
            XCTAssertLessThan(residual, 0.25, "kept frame \(item.id)")
        }
        PictureReport.section("Gyro selection", text)
    }

    #if canImport(CoreImage)
    /// Exercises the real CoreImage path the engine uses: a CIImage moved by a
    /// known shift and rotation, rendered to a luma plane, estimated, then
    /// warped back with FrameAligner.aligned. If the y-flip or rotation sign of
    /// the CoreImage helper were wrong, the aligned plane would not match the
    /// reference.
    func testCoreImageWarpMatchesPlaneEstimate() throws {
        let size = CGSize(width: CGFloat(width), height: CGFloat(height))
        let gray = CGColorSpaceCreateDeviceGray()
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                // The scene is defined in top-down plane rows, matching the
                // engine's rendered luma plane.
                let value = min(1, max(0, scene(Double(x), Double(y))))
                pixels[y * width + x] = UInt8((value * 255).rounded())
            }
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        guard let cgImage = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8,
                                    bytesPerRow: width, space: gray,
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                    provider: provider, decode: nil, shouldInterpolate: false,
                                    intent: .defaultIntent) else {
            XCTFail("could not make the test CGImage")
            return
        }
        let reference = CIImage(cgImage: cgImage)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        // Target content: shifted right 5 px and down 3 px in the plane and
        // turned 0.5 degrees clockwise on screen. Plane +dy (down) is -y in
        // CoreImage, and clockwise on screen is a negative CoreImage angle.
        let dx = 5.0
        let dy = 3.0
        let degrees = 0.5
        let angle = -degrees * .pi / 180
        let cosine = CGFloat(cos(angle))
        let sine = CGFloat(sin(angle))
        let cx = size.width * 0.5
        let cy = size.height * 0.5
        let shiftX = CGFloat(dx)
        let shiftY = CGFloat(-dy)
        // Forward content motion: p' = R(angle)(p - centre) + centre + shift.
        let tx = cx - (cosine * cx - sine * cy) + shiftX
        let ty = cy - (sine * cx + cosine * cy) + shiftY
        let contentTransform = CGAffineTransform(a: cosine, b: sine, c: -sine, d: cosine, tx: tx, ty: ty)
        // Rotation expands the bounding box. Rasterise the moved image in the
        // reference frame, as a camera frame would be, so both planes have the
        // same 512 x 384 size.
        let moved = reference.transformed(by: contentTransform)
        guard let targetImage = context.createCGImage(moved, from: reference.extent) else {
            XCTFail("could not rasterise the moved image")
            return
        }
        let target = CIImage(cgImage: targetImage)
        guard let referencePlane = FrameAligner.lumaPlane(from: reference, context: context),
              let targetPlane = FrameAligner.lumaPlane(from: target, context: context) else {
            XCTFail("could not render the luma planes")
            return
        }
        let estimate = FrameAligner.estimateTransform(reference: referencePlane, target: targetPlane)
        // Rasterise the warped image into the reference frame before comparing
        // planes pixel for pixel.
        let alignedImage = FrameAligner.aligned(target, transform: estimate, referenceExtent: reference.extent,
                                                planeWidth: referencePlane.width, planeHeight: referencePlane.height)
        guard let alignedCG = context.createCGImage(alignedImage.cropped(to: reference.extent), from: reference.extent) else {
            XCTFail("could not rasterise the aligned image")
            return
        }
        guard let alignedPlane = FrameAligner.lumaPlane(from: CIImage(cgImage: alignedCG), context: context) else {
            XCTFail("could not render the aligned plane")
            return
        }
        var dot: Double = 0
        var normA: Double = 0
        var normB: Double = 0
        var error: Double = 0
        XCTAssertEqual(alignedPlane.width, referencePlane.width)
        XCTAssertEqual(alignedPlane.height, referencePlane.height)
        // The moved frame was rasterised inside the fixed reference frame, so
        // the outer strip where it shifted out is clipped. Compare the interior
        // that actually contains scene in both frames.
        let margin = 16
        let planeWidth = min(alignedPlane.width, referencePlane.width)
        let planeHeight = min(alignedPlane.height, referencePlane.height)
        var count = 0
        for y in margin..<(planeHeight - margin) {
            for x in margin..<(planeWidth - margin) {
                let index = y * planeWidth + x
                let a = Double(referencePlane.values[index])
                let b = Double(alignedPlane.values[index])
                dot += a * b
                normA += a * a
                normB += b * b
                error += (a - b) * (a - b)
                count += 1
            }
        }
        let correlation = dot / sqrt(max(normA * normB, 1e-12))
        let rms = sqrt(error / Double(max(count, 1))) * 255
        let text = String(format: "CoreImage path (CIImage -> lumaPlane -> estimateTransform -> aligned -> lumaPlane): estimated shift (%.3f, %.3f) px, rotation %.3f deg, interior (16 px border excluded where the moved frame was clipped) correlation with reference %.4f, RMS difference %.3f/255.", estimate.dx, estimate.dy, estimate.rotationDegrees, correlation, rms)
        PictureReport.section("Frame alignment CoreImage path", text)
        XCTAssertEqual(estimate.dx, dx, accuracy: 0.75, "CoreImage estimated dx")
        XCTAssertEqual(estimate.dy, dy, accuracy: 0.75, "CoreImage estimated dy")
        XCTAssertEqual(estimate.rotationDegrees, degrees, accuracy: 0.1, "CoreImage estimated rotation")
        XCTAssertGreaterThan(correlation, 0.97)
        XCTAssertLessThan(rms, 12)
    }
    #endif
}
