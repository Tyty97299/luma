#if canImport(Metal)
import XCTest
import Foundation
import Metal
@testable import LumaMath

/// A synthetic bracket: three frames of one neutral scene at -2, 0 and +2 EV,
/// each clipped to [0, 1] and quantised to 10 bits, as a processed frame
/// would be. Index 0 is the dark frame, 1 the base frame, 2 the bright frame.
private func bracketFrames(_ scene: Plane) -> [Plane] {
    let quantum: Float = 1.0 / 1023.0
    return [-2.0, 0.0, 2.0].map { ev in
        let exposure = Float(pow(2.0, ev))
        return Plane(width: scene.width, height: scene.height, pixels: scene.pixels.map { pixel in
            let raw = pixel * exposure
            let clipped = Pixel(min(max(raw.x, 0), 1), min(max(raw.y, 0), 1), min(max(raw.z, 0), 1))
            return Pixel((clipped.x / quantum).rounded() * quantum,
                         (clipped.y / quantum).rounded() * quantum,
                         (clipped.z / quantum).rounded() * quantum)
        })
    }
}

/// Display-encoded 8-bit level along the engine's curve: ColorScience.filmic
/// (filmic shoulder plus the 1/2.2 encode) applied to linear light.
private func displayLevel(_ pixel: Pixel) -> Float {
    Float(ColorScience.filmic(Double(max(luma(pixel), 0)))) * 255
}

extension EnginePictureTests {
    // MARK: - 11. Exposure fusion and lighten on a synthetic bracket

    private func bracketSection(title: String,
                                note: String,
                                kernel: ([Plane], [Float], MTLDevice) throws -> Plane,
                                device: MTLDevice) throws -> String {
        var lines: [String] = [note, ""]

        // The gains come from the app's own Bright Night ladder, not a
        // hand-written list: three steps at -2, 0 and +2 EV (shutter x1/4, x1,
        // x4, equal ISO), so PhotoTuning.exposureGain reads 4, 1 and 0.25.
        let modeSteps = CaptureMode.brightNight.steps(baseSeconds: 1.0 / 60.0, iso: 100,
                                                       minSeconds: 1.0 / 8000.0, maxSeconds: 4.0)
        XCTAssertEqual(modeSteps.count, 3)
        let gains = modeSteps.map { step in
            PhotoTuning.exposureGain(seconds: step.seconds, iso: step.iso,
                                     referenceSeconds: modeSteps[1].seconds, referenceISO: modeSteps[1].iso)
        }

        // Highlight headroom: scene 1.6 linear. The base frame clips at 1.0.
        let highlightScene = Plane.flat(width: 8, height: 8, Pixel(1.6, 1.6, 1.6))
        let highlightOut = try kernel(bracketFrames(highlightScene), gains, device)
        let highlight = luma(highlightOut.pixels[4 * 8 + 4])
        let highlightStops = highlight > 0 ? log2(Double(highlight)) : -99.0

        // Ceiling: scene 4.0 linear clips all three frames; the fallback keeps
        // the darkest frame's ceiling (4.0 in base units, +2 stops).
        let ceilingScene = Plane.flat(width: 8, height: 8, Pixel(4.0, 4.0, 4.0))
        let ceilingOut = try kernel(bracketFrames(ceilingScene), gains, device)
        let ceiling = luma(ceilingOut.pixels[4 * 8 + 4])
        let ceilingStops = ceiling > 0 ? log2(Double(ceiling)) : -99.0

        // A second patch just above the bright frame's clip point (0.25).
        let midScene = Plane.flat(width: 8, height: 8, Pixel(0.5, 0.5, 0.5))
        let midOut = try kernel(bracketFrames(midScene), gains, device)
        let mid = luma(midOut.pixels[4 * 8 + 4])

        // Dark patch and a 12-step dark ramp at half-stop spacing.
        let darkScene = Plane.flat(width: 8, height: 8, Pixel(0.0005, 0.0005, 0.0005))
        let darkOut = try kernel(bracketFrames(darkScene), gains, device)
        let dark = luma(darkOut.pixels[4 * 8 + 4])
        let darkPercent = (dark / 0.0005 - 1) * 100

        let steps = (0..<12).map { Float(0.002 * pow(2.0, -Double(11 - $0) / 3.0)) }
        let darkRampScene = Plane(width: 12, height: 8) { x, _ in Pixel(steps[x], steps[x], steps[x]) }
        let darkRampFrames = bracketFrames(darkRampScene)
        let darkRampOut = try kernel(darkRampFrames, gains, device)
        var rampNonzero = 0, rampWithin = 0, baseNonzero = 0, baseWithin = 0
        for x in 0..<12 {
            let value = luma(darkRampOut.pixels[4 * 12 + x])
            let base = luma(darkRampFrames[1].pixels[4 * 12 + x])
            if value > 0 { rampNonzero += 1 }
            if abs(value - steps[x]) <= 0.25 * steps[x] { rampWithin += 1 }
            if base > 0 { baseNonzero += 1 }
            if abs(base - steps[x]) <= 0.25 * steps[x] { baseWithin += 1 }
        }

        // Neutral grey 0.18 across the blend.
        let greyScene = Plane.flat(width: 8, height: 8, Pixel(0.18, 0.18, 0.18))
        let greyOut = try kernel(bracketFrames(greyScene), gains, device)
        let grey = greyOut.pixels[4 * 8 + 4]
        let greySpread = (max(grey.x, max(grey.y, grey.z)) - min(grey.x, min(grey.y, grey.z))) * 255
        let greyError = (luma(grey) / 0.18 - 1) * 100

        // Smooth 7-stop gradient 0.02 to 2.56 linear, 256 px wide: error and seam.
        let gradientScene = Plane(width: 256, height: 8) { x, _ in
            let value = Float(0.02 * pow(2.0, 7.0 * Double(x) / 255.0))
            return Pixel(value, value, value)
        }
        let gradientOut = try kernel(bracketFrames(gradientScene), gains, device)
        var gradientMean: Float = 0
        var gradientMax: Float = 0
        var gradientSeam: Float = 0
        var previousOut: Float = 0, previousTruth: Float = 0
        for x in 0..<256 {
            let out = displayLevel(gradientOut.pixels[4 * 256 + x])
            let truth = displayLevel(gradientScene.pixels[4 * 256 + x])
            let error = abs(out - truth)
            gradientMean += error / 256
            gradientMax = max(gradientMax, error)
            if x > 0 {
                let excess = abs(out - previousOut) - abs(truth - previousTruth)
                gradientSeam = max(gradientSeam, excess)
            }
            previousOut = out
            previousTruth = truth
        }

        // Seam between flat and textured highlight zones, both scene 1.6 with a
        // 20% 2x2 checker on the right half only. Right minus left mean level,
        // compared with the truth's own difference (checker + filmic).
        let blockScene = Plane(width: 96, height: 48) { x, y in
            let checker: Float = ((x / 2 + y / 2) % 2 == 0) ? 1 : -1
            let value: Float = x < 48 ? 1.6 : 1.6 * (1 + 0.2 * checker)
            return Pixel(value, value, value)
        }
        let blockOut = try kernel(bracketFrames(blockScene), gains, device)
        func blockMeans(_ plane: Plane) -> (left: Float, right: Float) {
            var left: Float = 0, right: Float = 0
            for x in 40..<46 { left += displayLevel(plane.pixels[24 * 96 + x]) / 6 }
            for x in 50..<56 { right += displayLevel(plane.pixels[24 * 96 + x]) / 6 }
            return (left, right)
        }
        let blockTruth = blockMeans(blockScene)
        let blockOutMeans = blockMeans(blockOut)
        let blockSeam = (blockOutMeans.right - blockOutMeans.left) - (blockTruth.right - blockTruth.left)

        lines.append(String(format: "Highlight: scene 1.6 linear (base frame clips at 1.0) -> %.3f linear, %+.2f stop above the base clip point. Scene 0.5 -> %.3f.", highlight, highlightStops, mid))
        lines.append(String(format: "Ceiling: scene 4.0 linear (all three frames clip; fallback keeps the darkest frame's ceiling) -> %.3f linear, %+.2f stops above the base clip point.", ceiling, ceilingStops))
        lines.append(String(format: "Shadows: scene 0.0005 -> %.5f (%+.0f%% against truth); 12-step dark ramp (0.000157 to 0.002, half-stop steps): nonzero %d/12 (base frame %d/12), within 25%% %d/12 (base frame %d/12).", dark, darkPercent, rampNonzero, baseNonzero, rampWithin, baseWithin))
        lines.append(String(format: "Neutral grey 0.18: output %.2f/%.2f/%.2f on 8-bit levels, channel spread %.3f levels, luma error %+.2f%%.", grey.x * 255, grey.y * 255, grey.z * 255, greySpread, greyError))
        lines.append(String(format: "Smooth 7-stop gradient (256 px, 0.02 to 2.56): display error mean %.2f, max %.2f levels; seam = max excess adjacent step %+.2f levels.", gradientMean, gradientMax, gradientSeam))
        lines.append(String(format: "Frame seam (flat 1.6 next to a texture at 1.6 +/- 20%%): mean right-minus-left level differs from truth by %+.2f levels.", blockSeam))
        let passed = highlight > 1.55 && abs(mid - 0.5) < 0.01 && abs(darkPercent) < 30
            && ceiling > 3.9 && abs(ceiling - 4.0) < 0.05
            && rampNonzero == 12 && rampWithin >= 10 && rampNonzero > baseNonzero
            && greySpread < 0.1 && abs(greyError) < 0.5
            && gradientMean < 0.5 && abs(gradientSeam) < 1.0 && abs(blockSeam) < 1.0
        lines.append("")
        lines.append("verdict: \(passed ? "pass" : "check") (guards: highlight > 1.55 linear at scene 1.6 and ceiling 4.0 +/- 0.05 linear at scene 4.0, 0.5 within 0.01, dark within 30%, dark ramp 12/12 nonzero and at least 10/12 within 25%, grey spread < 0.1 level and error < 0.5%, gradient error mean < 0.5 level, seam within 1 level)")
        XCTAssertTrue(passed, "\(title) numbers outside the guarded bounds")
        return lines.joined(separator: "\n")
    }

    func testExposureFusionOnSyntheticBracket() throws {
        let (device, _) = try requireGPU()
        let text = try bracketSection(title: "Exposure fusion",
                                      note: "`luma_fuse` with the engine's arguments (PhotoTuning.bracket(): shadowHigh 0.08, shadowPower 3, highlightLow 0.92, highlightHigh 0.995; gains 4, 1, 0.25 from PhotoTuning.exposureGain, driven by the app's Bright Night ladder) on three frames of one neutral scene at -2, 0 and +2 EV (10-bit quantised, clipped to [0, 1]). Weights come from the raw frames; the blend adds gain-normalised radiance. Output is read in the base frame's exposure units; display levels use ColorScience.filmic.",
                                      kernel: { frames, gains, device in try self.fuseKernel(frames, gains: gains, device: device) },
                                      device: device)
        PictureReport.section("Exposure fusion", text)
    }

    /// Long Exposure uses seven equal-exposure frames. In that case the kernel
    /// must take the per-channel maximum across frames (not the mean, and not
    /// one luma-winning frame). Each frame has a colour peak whose channels
    /// peak in different frames, so the expected per-channel maximum mixes
    /// frames and a luma-winner branch would lose it.
    private func lightenEqualGainSection(device: MTLDevice) throws -> (text: String, worst: Float) {
        let width = 32, height = 8
        var frames: [Plane] = []
        for index in 0..<7 {
            let frame = Plane(width: width, height: height) { x, _ in
                if x == index * 4 + 1 {
                    return Pixel(0.10 + 0.08 * Float(index),
                                 0.90 - 0.07 * Float(index),
                                 0.30 + 0.05 * Float(index))
                }
                let base: Float = 0.04 + 0.01 * Float(index)
                return Pixel(base, base, base)
            }
            frames.append(frame)
        }
        let output = try lightenKernel(frames, gains: [Float](repeating: 1, count: 7), device: device)
        var worst: Float = 0
        for index in 0..<(width * height) {
            var expected = Pixel.zero
            for frame in frames {
                let pixel = frame.pixels[index]
                expected = Pixel(max(expected.x, pixel.x), max(expected.y, pixel.y), max(expected.z, pixel.z))
            }
            let got = output.pixels[index]
            worst = max(worst, abs(got.x - expected.x), abs(got.y - expected.y), abs(got.z - expected.z))
        }
        let text = String(format: "Equal-exposure lighten (Long Exposure path: seven frames, gains all 1, 32 x 8 with colour peaks that mix across frames): output equals the pixel-wise per-channel maximum, worst channel error %.4f (Float16 texture; a luma-winner branch would drop the mixed peak).", worst)
        XCTAssertLessThan(worst, 0.002, "seven equal-exposure frames must give the per-channel maximum")
        return (text, worst)
    }

    func testLightenOnSyntheticBracket() throws {
        let (device, _) = try requireGPU()
        let text = try bracketSection(title: "Lighten",
                                      note: "`luma_lighten` in one pass (PhotoTuning.bracket().highlightHigh 0.995; gains 4, 1, 0.25 from PhotoTuning.exposureGain, driven by the app's Bright Night ladder) on the same three-frame bracket (-2, 0 and +2 EV, 10-bit quantised, clipped to [0, 1]). Among frames with max channel <= highlightHigh the one with the largest raw luma wins (finest quantisation); all clipped falls back to the highest normalised radiance; equal gains keep the per-channel maximum. Output is read in the base frame's exposure units; display levels use ColorScience.filmic.",
                                      kernel: { frames, gains, device in try self.lightenKernel(frames, gains: gains, device: device) },
                                      device: device)
        let equal = try lightenEqualGainSection(device: device)
        let verdict = equal.worst < 0.002 ? "pass" : "check"
        PictureReport.section("Lighten", text + "\n\n" + equal.text + "\nverdict: \(verdict) (equal-gain branch guard: worst error < 0.002)")
    }
}
#endif
