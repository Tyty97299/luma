#if canImport(Metal)
import XCTest
import Foundation
import Metal
#if canImport(CoreImage)
import CoreImage
import CoreGraphics
#endif
@testable import LumaMath

extension EnginePictureTests {
    // MARK: - 4. Dark frame

    func testDarkRampShadowLiftKeepsPureBlackBlack() throws {
        let (device, _) = try requireGPU()
        let steps = 64
        let columns = 4
        let width = steps * columns
        let height = 32
        let ramp = Plane(width: width, height: height) { x, _ in
            let step = x / columns
            return Pixel(repeating: Float(step) / Float(steps - 1) * 0.02)
        }
        var off = standardToneMap
        off.shadowLift = 0
        let cases: [(name: String, beforeBlack: Float, beforeLevels: Int, settings: PhotoTuning.ToneMap)] = [
            ("shadow lift off (0.00)", 0.0000, 29, off),
            ("Standard look (0.25)", 0.0250, 27, standardToneMap),
            ("Natural look (0.60)", 0.1086, 24, PhotoTuning.toneMap(look: .natural, mode: .photo, tuningContrast: 1, skinProtect: true)),
            ("Bright Night (0.95)", 0.0950, 26, PhotoTuning.toneMap(look: .standard, mode: .brightNight, tuningContrast: 1, skinProtect: true))
        ]
        var lines: [String] = [
            "dark ramp: 64 steps from linear 0.000 to 0.020, 256 x 32 pixels, real luma_tonemap with the shared PhotoTuning presets",
            "before = pass 5 (runs 49451141335 and 49452057779, same ramp); after = this run",
            "",
            "| preset | pure black before (8-bit) | pure black after (8-bit) | bright end of ramp | distinct 8-bit levels before -> after | largest group | monotonic |",
            "| --- | --- | --- | --- | --- | --- | --- |"
        ]
        var worstBlack: Float = 0
        for entry in cases {
            let output = try toneMap(ramp, parameters: entry.settings, device: device)
            var levels: [Float] = []
            for step in 0..<steps {
                let x = step * columns + columns / 2
                levels.append(luma(output.pixels[(height / 2) * width + x]))
            }
            let minimum = levels.min() ?? 0
            let maximum = levels.max() ?? 0
            worstBlack = max(worstBlack, minimum)
            let monotonic = zip(levels, levels.dropFirst()).allSatisfy { $1 >= $0 - 1e-5 }
            let codes = levels.map { Int(($0 * 255).rounded()) }
            let distinct = Set(codes).count
            var largestGroup = 0
            for code in Set(codes) {
                largestGroup = max(largestGroup, codes.filter { $0 == code }.count)
            }
            let blackShare = Double(output.pixels.filter { $0.x <= 1e-4 && $0.y <= 1e-4 && $0.z <= 1e-4 }.count) / Double(output.pixels.count) * 100
            let whiteShare = Double(output.pixels.filter { $0.x >= 0.999 && $0.y >= 0.999 && $0.z >= 0.999 }.count) / Double(output.pixels.count) * 100
            lines.append(String(format: "| %@ | %.4f (%.1f/255) | %.4f (%.1f/255) | %.4f | %d -> %d | %d steps | %@ |", entry.name, entry.beforeBlack, entry.beforeBlack * 255, minimum, minimum * 255, maximum, entry.beforeLevels, distinct, largestGroup, monotonic ? "yes" : "no"))
            XCTAssertLessThanOrEqual(minimum, 1.0 / 255.0 + 0.0005, "\(entry.name): pure black must read 0 or within 1/255")
            XCTAssertLessThan(maximum, 0.99, entry.name)
            XCTAssertTrue(monotonic, entry.name)
            XCTAssertGreaterThanOrEqual(distinct, 23, entry.name)
            XCTAssertLessThanOrEqual(distinct, 30, entry.name)
            XCTAssertGreaterThanOrEqual(distinct, entry.beforeLevels - 1, "\(entry.name): the dark end must keep its level count")
            XCTAssertLessThanOrEqual(largestGroup, 5, entry.name)
            XCTAssertLessThan(whiteShare, 0.01, entry.name)
            // The first ramp step is pure black (1/64 of the pixels); with the
            // black foot it stays pure black at every lift.
            XCTAssertGreaterThan(blackShare, 0.5, entry.name)
            XCTAssertLessThan(blackShare, 3.0, entry.name)
        }
        lines.append("")
        lines.append(String(format: "reading: every preset now lands pure black at or within 1/255 of zero (worst %.4f, %.2f/255); the before values were 0.0250 (6.4/255, Standard), 0.1086 (27.7/255, Natural) and 0.0950 (24.2/255, Bright Night) in pass 5. The colour-contrast pedestal that Natural's contrast 0.9 adds at black is taken off with the same black foot. Level count kept, ramp monotonic, no white clipping, and the first ramp step stays pure black (1.6%% of frame pixels).", worstBlack, worstBlack * 255))
        PictureReport.section("Dark frame and shadow lift", lines.joined(separator: "\n"))
    }

    // MARK: - 5. High-contrast edge and the halo guard

    func testHaloGuardBoundedOvershootAtHardSteps() throws {
        let (device, _) = try requireGPU()
        struct GuardName {
            let name: String
            let halo: Float
            let overshoot: Float
        }
        let guards: [GuardName] = [
            GuardName(name: "strict 1.0", halo: 1.0, overshoot: 0),
            GuardName(name: "halo 1.6, no slack", halo: 1.6, overshoot: 0),
            GuardName(name: "slack 1%", halo: 1.6, overshoot: 0.01),
            GuardName(name: "slack 2% (chosen)", halo: 1.6, overshoot: 0.02),
            GuardName(name: "slack 2.5%", halo: 1.6, overshoot: 0.025),
            GuardName(name: "slack 5%", halo: 1.6, overshoot: 0.05),
            GuardName(name: "unguarded 50%", halo: 4.0, overshoot: 0.5)
        ]
        let sizes: [(width: Int, height: Int)] = [(128, 128), (512, 64), (4032, 16)]
        let contrasts: [(dark: Float, bright: Float)] = [(0.05, 0.60), (0.10, 0.85), (0.02, 0.20)]
        let denoise = PhotoTuning.denoise(iso: 400, strength: 0.5)
        let chosenDetail = PhotoTuning.detail(amount: 0.5, width: 4032, height: 16)
        XCTAssertEqual(chosenDetail.haloLimit, 1.6, accuracy: 1e-6)
        XCTAssertEqual(chosenDetail.overshoot, 0.02, accuracy: 1e-6)

        var lines: [String] = [
            "vertical hard step, engine order: luma_tonemap (Standard) -> two-pass luma_denoise (PhotoTuning.denoise ISO 400, strength 0.5: sigmaRange \(String(format: "%.5f", denoise.sigmaRange)), sigmaSpace \(String(format: "%.1f", denoise.sigmaSpace)), radius \(denoise.radius)) -> luma_detail (PhotoTuning.detail amount 0.5, fine/coarse Gaussian sigmas from the frame size).",
            "Each cell is edge gain% (overshoot % of the step): gain = largest |after - before| within 8 px of the edge; overshoot = largest excursion past a plateau within 7 px. Before = the tonemapped, denoised step.",
            "\"slack\" is the overshoot budget of the guard as a fraction of the local tonal range (high - low).",
            "",
            "| frame (fine/coarse sigma) | step, linear | strict 1.0 | halo 1.6 | slack 1% | slack 2% chosen | slack 2.5% | slack 5% | unguarded 50% |",
            "| --- | --- | --- | --- | --- | --- | --- | --- | --- |"
        ]
        var chosenWorstOvershoot: Float = 0
        var chosenLeastOvershoot: Float = .greatestFiniteMagnitude
        var chosenLeastGain: Float = .greatestFiniteMagnitude
        var chosenMostGain: Float = 0
        var strictWorstGain: Float = 0
        var unguardedWorstOvershoot: Float = 0
        for size in sizes {
            let detail = PhotoTuning.detail(amount: 0.5, width: size.width, height: size.height)
            for contrast in contrasts {
                let frame = Plane(width: size.width, height: size.height) { x, _ in
                    Pixel(repeating: x < size.width / 2 ? contrast.dark : contrast.bright)
                }
                let tonemapped = try toneMap(frame, parameters: standardToneMap, device: device)
                let denoised = try denoiseWith(tonemapped, parameters: denoise, device: device)
                let fine = gaussianBlur(denoised, sigma: Float(detail.fineSigma))
                let coarse = gaussianBlur(denoised, sigma: Float(detail.coarseSigma))
                let edgeX = size.width / 2
                let rowIndex = size.height / 2
                let before = lumaRow(denoised, row: rowIndex)
                let darkPlateau = before[0..<20].reduce(0, +) / 20
                let brightPlateau = before[(size.width - 20)..<size.width].reduce(0, +) / 20
                let step = max(brightPlateau - darkPlateau, 1e-6)
                var cells: [String] = []
                for guardSpec in guards {
                    let out = try detailKernel(denoised, fine: fine, coarse: coarse, parameters: detail,
                                               haloLimit: guardSpec.halo, overshoot: guardSpec.overshoot, device: device)
                    let row = lumaRow(out, row: rowIndex)
                    let over = max(0, (row[edgeX..<(edgeX + 7)].max() ?? brightPlateau) - brightPlateau) / step * 100
                    let under = max(0, darkPlateau - (row[(edgeX - 7)..<edgeX].min() ?? darkPlateau)) / step * 100
                    let overshoot = max(over, under)
                    var gain: Float = 0
                    for x in (edgeX - 8)..<(edgeX + 8) {
                        gain = max(gain, abs(row[x] - before[x]) / step * 100)
                    }
                    cells.append(String(format: "%.2f (%.2f)", gain, overshoot))
                    if guardSpec.overshoot == 0 {
                        // Strict guard and haloLimit without slack are the same at a
                        // hard step: the pixel is its own extreme, the bound is 0.
                        XCTAssertEqual(gain, 0, accuracy: 0.02, "\(guardSpec.name) \(size.width) \(contrast.dark)")
                        strictWorstGain = max(strictWorstGain, gain)
                    }
                    if guardSpec.halo == 1.6 && guardSpec.overshoot == 0.02 {
                        XCTAssertGreaterThan(gain, 0.3, "\(size.width) \(contrast.dark)")
                        XCTAssertLessThanOrEqual(overshoot, 1.0, "\(size.width) \(contrast.dark)")
                        chosenWorstOvershoot = max(chosenWorstOvershoot, overshoot)
                        chosenLeastOvershoot = min(chosenLeastOvershoot, overshoot)
                        chosenLeastGain = min(chosenLeastGain, gain)
                        chosenMostGain = max(chosenMostGain, gain)
                    }
                    if guardSpec.overshoot == 0.5 {
                        unguardedWorstOvershoot = max(unguardedWorstOvershoot, overshoot)
                        XCTAssertGreaterThan(overshoot, 5.0, "\(size.width) \(contrast.dark)")
                    }
                }
                lines.append(String(format: "| %dx%d (%.2f/%.2f) | %.2f -> %.2f | ", size.width, size.height, detail.fineSigma, detail.coarseSigma, contrast.dark, contrast.bright) + cells.joined(separator: " | ") + " |")
            }
        }
        lines.append("")
        lines.append(String(format: "reading: the strict guard (haloLimit 1.0 or 1.6, no slack) throws away 100%% of the detail at every hard step: gain 0.00%% and overshoot 0.00%% in all nine cases (the largest strict gain seen was %.3f%%). Raising haloLimit alone changes nothing, because at a hard step the pixel is its own local extreme and the clamp bound is zero. The chosen guard keeps haloLimit 1.6 and adds a slack of 2%% of the local tonal range: every hard step gets a real edge gain (%.2f%% to %.2f%% of the step) with overshoot %.2f%% to %.2f%%, all at or under the 1%% limit. At 2.5%% slack the overshoot crosses 1%%; unguarded detail would put up to %.1f%% overshoot on the same steps. The guard ships with overshoot 0.02 (PhotoTuning.detail).", strictWorstGain, chosenLeastGain, chosenMostGain, chosenLeastOvershoot, chosenWorstOvershoot, unguardedWorstOvershoot))
        PictureReport.section("High-contrast edge (halo guard)", lines.joined(separator: "\n"))
    }
}
#endif
