#if canImport(Metal)
import XCTest
import Foundation
import Metal
@testable import LumaMath

/// sRGB 8-bit to linear light, channel by channel.
private func srgb8Linear(_ value: Int) -> Double {
    let v = Double(value) / 255.0
    return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
}

private func srgb8Pixel(_ r: Int, _ g: Int, _ b: Int) -> Pixel {
    Pixel(Float(srgb8Linear(r)), Float(srgb8Linear(g)), Float(srgb8Linear(b)))
}

/// CIE L*a*b* (D65, sRGB primaries) from a linear RGB pixel, for delta-E 76.
private func linearLab(_ p: Pixel) -> (l: Double, a: Double, b: Double) {
    let r = Double(p.x), g = Double(p.y), b = Double(p.z)
    let x = (0.4124564 * r + 0.3575761 * g + 0.1804375 * b) / 0.95047
    let y = 0.2126729 * r + 0.7151522 * g + 0.0721750 * b
    let z = (0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / 1.08883
    func f(_ v: Double) -> Double { v > 0.008856 ? cbrt(v) : 7.787 * v + 16.0 / 116.0 }
    let fx = f(x), fy = f(y), fz = f(z)
    return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
}

private func deltaE76(_ a: Pixel, _ b: Pixel) -> Double {
    let la = linearLab(a), lb = linearLab(b)
    return ((la.l - lb.l) * (la.l - lb.l) + (la.a - lb.a) * (la.a - lb.a) + (la.b - lb.b) * (la.b - lb.b)).squareRoot()
}

private func relativePercent(_ value: Pixel, _ truth: Pixel) -> Double {
    let d = value - truth
    let err = (d.x * d.x + d.y * d.y + d.z * d.z).squareRoot()
    let ref = (truth.x * truth.x + truth.y * truth.y + truth.z * truth.z).squareRoot()
    return ref > 1e-6 ? Double(err / ref) * 100 : 0
}

extension EnginePictureTests {
    // MARK: - 10. Demosaic on synthetic mosaics built from a known scene

    private static let colorChecker: [(name: String, r: Int, g: Int, b: Int)] = [
        ("dark skin", 115, 82, 68), ("light skin", 194, 150, 130), ("blue sky", 98, 122, 157),
        ("foliage", 87, 108, 67), ("blue flower", 133, 128, 177), ("bluish green", 103, 189, 170),
        ("orange", 214, 126, 44), ("purplish blue", 80, 91, 166), ("moderate red", 193, 90, 99),
        ("purple", 94, 60, 108), ("yellow green", 157, 188, 64), ("orange yellow", 224, 163, 46),
        ("blue", 56, 61, 150), ("green", 70, 148, 73), ("red", 175, 54, 60),
        ("yellow", 231, 199, 31), ("magenta", 187, 86, 149), ("cyan", 8, 133, 161),
        ("white 9.5", 243, 243, 242), ("neutral 8", 200, 200, 200), ("neutral 6.5", 160, 160, 160),
        ("neutral 5", 122, 122, 122), ("neutral 3.5", 85, 85, 85), ("black 2", 52, 52, 52)
    ]

    func testDemosaicOnSyntheticMosaics() throws {
        let (device, _) = try requireGPU()
        var lines: [String] = [
            "`luma_demosaic` (Hamilton-Adams edge-directed green, colour-difference red and blue, PhotoTuning.demosaic(): greenGradient 1, edgeDirected 1, clampGreen 1) on synthetic RGGB mosaics built from known linear scenes (16-bit raw, identity white balance and colour matrix, 5x5 window).",
            ""
        ]

        // 1. Colour chart: 24 patches, 32 px each with a 4 px gutter.
        let patch = 32, gap = 4, columns = 6
        let chartW = columns * (patch + gap) + gap
        let chartH = 4 * (patch + gap) + gap
        var chartPixels = [Pixel](repeating: .zero, count: chartW * chartH)
        var truth: [Pixel] = []
        var boxes: [(Int, Int, Int, Int)] = []
        for (index, entry) in Self.colorChecker.enumerated() {
            let linear = srgb8Pixel(entry.r, entry.g, entry.b)
            truth.append(linear)
            let row = index / columns, column = index % columns
            let y0 = gap + row * (patch + gap), x0 = gap + column * (patch + gap)
            boxes.append((x0, y0, patch, patch))
            for y in y0..<(y0 + patch) {
                for x in x0..<(x0 + patch) {
                    chartPixels[y * chartW + x] = linear
                }
            }
        }
        let chartOut = try demosaic(Plane(width: chartW, height: chartH, pixels: chartPixels), device: device)
        var deltaEs: [Double] = []
        var percents: [Double] = []
        var chartRows: [String] = [
            "",
            "Colour chart: 24 patches, 32 x 32 px, interior 20 x 20 px averaged. delta-E is CIE76 in L*a*b* (D65); % is the Euclidean RGB distance over the patch norm.",
            "",
            "| patch | sRGB 8-bit | delta-E | error % |",
            "| --- | --- | --- | --- |"
        ]
        for (index, entry) in Self.colorChecker.enumerated() {
            let (x0, y0, w, h) = boxes[index]
            var sum = Pixel.zero
            var count = 0
            for y in (y0 + 6)..<(y0 + h - 6) {
                for x in (x0 + 6)..<(x0 + w - 6) {
                    sum += chartOut.pixels[y * chartW + x]
                    count += 1
                }
            }
            let mean = sum / Float(count)
            let de = deltaE76(mean, truth[index])
            let pct = relativePercent(mean, truth[index])
            deltaEs.append(de)
            percents.append(pct)
            chartRows.append(String(format: "| %@ | %d,%d,%d | %.2f | %.2f%% |", entry.name, entry.r, entry.g, entry.b, de, pct))
        }
        let worstDE = deltaEs.max() ?? 0
        let meanDE = deltaEs.reduce(0, +) / Double(deltaEs.count)
        let meanPct = percents.reduce(0, +) / Double(percents.count)
        let maxPct = percents.max() ?? 0
        lines.append(String(format: "Colour chart: delta-E mean %.2f, max %.2f (worst patch: %@); RGB error mean %.2f%%, max %.2f%%.",
                            meanDE, worstDE, Self.colorChecker[deltaEs.firstIndex(of: worstDE) ?? 0].name, meanPct, maxPct))
        lines.append(contentsOf: chartRows)
        XCTAssertEqual(deltaEs.count, 24)

        // 2. Neutral grey ramp: 256 columns, linear 0.02 to 0.95.
        let rampW = 256, rampH = 40
        let ramp = Plane(width: rampW, height: rampH) { x, _ in
            let value = Float(0.02 + 0.93 * Double(x) / Double(rampW - 1))
            return Pixel(value, value, value)
        }
        let rampOut = try demosaic(ramp, device: device)
        var maxSpread: Float = 0
        var sumSpread: Float = 0
        var maxLumaError: Float = 0
        var sumLumaError: Float = 0
        var rampSamples = 0
        for y in 4..<(rampH - 4) {
            for x in 8..<(rampW - 8) {
                let out = rampOut.pixels[y * rampW + x]
                let expected = ramp.pixels[y * rampW + x]
                let spread = max(out.x, max(out.y, out.z)) - min(out.x, min(out.y, out.z))
                let error = abs(luma(out) - expected.x)
                maxSpread = max(maxSpread, spread)
                sumSpread += spread
                maxLumaError = max(maxLumaError, error)
                sumLumaError += error
                rampSamples += 1
            }
        }
        lines.append("")
        lines.append(String(format: "Grey ramp (256 px, 0.02 to 0.95 linear, neutral): channel spread max %.3f/255 (mean %.4f/255); luma error max %.3f/255 (mean %.4f/255).",
                            maxSpread * 255, sumSpread / Float(rampSamples) * 255, maxLumaError * 255, sumLumaError / Float(rampSamples) * 255))

        // 3. Slanted neutral edge, 8 degrees, 0.12 to 0.78 linear, 4x4 supersampled.
        let edgeN = 96
        let slope = 0.14
        let norm = (1 + slope * slope).squareRoot()
        var edgePixels = [Pixel](repeating: .zero, count: edgeN * edgeN)
        var signedAtCentre = [Float](repeating: 0, count: edgeN * edgeN)
        let sub = 4
        for y in 0..<edgeN {
            for x in 0..<edgeN {
                var accumulated: Float = 0
                for sy in 0..<sub {
                    for sx in 0..<sub {
                        let px = Double(x) + (Double(sx) + 0.5) / Double(sub)
                        let py = Double(y) + (Double(sy) + 0.5) / Double(sub)
                        let signed = (px - (48 + slope * (py - 48))) / norm
                        let coverage = min(max(0.5 + signed, 0), 1)
                        accumulated += Float(coverage * 0.78 + (1 - coverage) * 0.12)
                    }
                }
                let value = accumulated / Float(sub * sub)
                edgePixels[y * edgeN + x] = Pixel(value, value, value)
                signedAtCentre[y * edgeN + x] = Float(((Double(x) + 0.5) - (48 + slope * ((Double(y) + 0.5) - 48))) / norm)
            }
        }
        let edge = Plane(width: edgeN, height: edgeN, pixels: edgePixels)
        let edgeOut = try demosaic(edge, device: device)
        var zipperSum: Double = 0
        var bandCount = 0
        var fringeMax: Float = 0
        for index in 0..<(edgeN * edgeN) {
            guard abs(signedAtCentre[index]) < 4 else { continue }
            let out = edgeOut.pixels[index]
            let truthLuma = luma(edge.pixels[index])
            let delta = Double(luma(out) - truthLuma)
            zipperSum += delta * delta
            bandCount += 1
            let chroma = max(out.x, max(out.y, out.z)) - min(out.x, min(out.y, out.z))
            fringeMax = max(fringeMax, chroma)
        }
        let step: Float = 0.66
        let zipper = (zipperSum / Double(max(bandCount, 1))).squareRoot() / Double(step) * 100
        let fringe = Double(fringeMax / step) * 100
        lines.append(String(format: "Slanted edge (96 x 96, 8 degrees, neutral step 0.66, band +/-4 px): zipper = luma RMS error %.3f%% of the step; colour fringing = max channel spread %.3f%% of the step.",
                            zipper, fringe))

        // 4. Fine monochrome line pairs at the Nyquist limit of the colour grid:
        // 2 px bright / 2 px dark (period 4 px), vertical and horizontal.
        let lineN = 64
        let amplitude: Float = 0.70
        var falseColourMean: Double = 0
        var falseColourMax: Double = 0
        var contrastMin: Double = 200
        for vertical in [true, false] {
            let stripes = Plane(width: lineN, height: lineN) { x, y in
                let coordinate = vertical ? x : y
                let value: Float = (coordinate % 4) < 2 ? 0.85 : 0.15
                return Pixel(value, value, value)
            }
            let out = try demosaic(stripes, device: device)
            var chromaSum: Double = 0
            var chromaMax: Double = 0
            var count = 0
            var brightLumaSum: Double = 0, darkLumaSum: Double = 0
            var brightCount = 0, darkCount = 0
            for y in 8..<(lineN - 8) {
                for x in 8..<(lineN - 8) {
                    let pixel = out.pixels[y * lineN + x]
                    let squared = (pixel.x - pixel.y) * (pixel.x - pixel.y) + (pixel.z - pixel.y) * (pixel.z - pixel.y)
                    let chroma = Double(squared).squareRoot() / 2.0.squareRoot()
                    chromaSum += chroma
                    chromaMax = max(chromaMax, chroma)
                    count += 1
                    let coordinate = vertical ? x : y
                    if (coordinate % 4) < 2 {
                        brightLumaSum += Double(luma(pixel)); brightCount += 1
                    } else {
                        darkLumaSum += Double(luma(pixel)); darkCount += 1
                    }
                }
            }
            let mean = chromaSum / Double(count) / Double(amplitude) * 100
            let maximum = chromaMax / Double(amplitude) * 100
            let contrast = (brightLumaSum / Double(brightCount) - darkLumaSum / Double(darkCount)) / Double(amplitude) * 100
            falseColourMean = max(falseColourMean, mean)
            falseColourMax = max(falseColourMax, maximum)
            contrastMin = min(contrastMin, contrast)
        }
        lines.append(String(format: "Line pair (2 px bright / 2 px dark, 0.85 / 0.15 neutral, period 4 px = Nyquist of the colour sampling; vertical and horizontal): false colour = chroma RMS %.2f%% and max %.2f%% of the stripe amplitude; luma contrast kept %.1f%%.",
                            falseColourMean, falseColourMax, contrastMin))

        let rampGuard: Float = 1.0 / 255.0
        let verdict = (meanDE <= 0.5 && worstDE <= 1.0 && meanPct <= 1.0 && maxPct <= 1.5
            && maxSpread <= rampGuard && maxLumaError <= rampGuard
            && zipper <= 1.0 && fringe <= 5.0 && falseColourMax <= 1.0 && contrastMin >= 95.0) ? "pass" : "check"
        XCTAssertLessThanOrEqual(meanDE, 0.5)
        XCTAssertLessThanOrEqual(worstDE, 1.0)
        XCTAssertLessThanOrEqual(meanPct, 1.0)
        XCTAssertLessThanOrEqual(maxPct, 1.5)
        XCTAssertLessThanOrEqual(maxSpread, rampGuard, "grey ramp channel spread")
        XCTAssertLessThanOrEqual(maxLumaError, rampGuard, "grey ramp luma error")
        XCTAssertLessThanOrEqual(zipper, 1.0)
        XCTAssertLessThanOrEqual(fringe, 5.0)
        XCTAssertLessThanOrEqual(falseColourMax, 1.0)
        XCTAssertGreaterThanOrEqual(contrastMin, 95.0)
        lines.append("")
        lines.append("verdict: \(verdict) (guards: chart delta-E mean <= 0.5 and max <= 1.0, RGB error mean <= 1% and max <= 1.5%, ramp channel spread <= 1/255 and luma error <= 1/255, zipper <= 1% of the step, colour fringing <= 5% of the step, line-pair false colour max <= 1% of the amplitude, luma contrast >= 95%)")
        PictureReport.section("Demosaic", lines.joined(separator: "\n"))
    }
}
#endif
