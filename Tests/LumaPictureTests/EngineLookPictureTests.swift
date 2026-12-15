#if canImport(Metal)
import XCTest
import Foundation
import Metal
#if canImport(CoreImage)
import CoreImage
import CoreGraphics
@testable import LumaMath

extension EnginePictureTests {
    // MARK: - 12. CoreImage stages: look and CIColorMatrix white balance

    /// Published blackbody xy on the CIE 1931 2-degree Planckian locus
    /// (3000 K and 4500 K) and at 6500 K, from the CIE 1931 colour matching
    /// functions. The bench builds its neutral patch from these numbers, not
    /// from ColorScience, so the check is not circular.
    private static let kelvinReference: [(kelvin: Double, x: Double, y: Double)] = [
        (3000, 0.4369, 0.4041),
        (4500, 0.3608, 0.3635),
        (6500, 0.3135, 0.3236)
    ]

    /// Linear Display P3 RGB of illuminant xy (Y = 1), normalised on green.
    private func illuminantP3(x: Double, y: Double) -> (r: Double, g: Double, b: Double) {
        let X = x / y, Y = 1.0, Z = (1 - x - y) / y
        let r = 2.493496911941425 * X - 0.9313836179191239 * Y - 0.40271078445071684 * Z
        let g = -0.8294889695615747 * X + 1.7626640603183463 * Y + 0.023624685841943577 * Z
        let b = 0.03584583024378447 * X - 0.07617238926804182 * Y + 0.9568845240076872 * Z
        return (r / g, 1, b / g)
    }

    func testCoreImageWhiteBalanceKeepsANeutralPatchNeutral() throws {
        let context = lumaCIContext()
        let reference = illuminantP3(x: 0.3135, y: 0.3236)
        var lines: [String] = [
            "The engine's white balance filter (`PhotoLook.applyWhiteBalance`: `CIColorMatrix` in the CoreImage working space) through the CoreImage software renderer, linear Display P3, 5 x 5 patches, centre pixel read back.",
            "Gains come from `ColorScience.whiteBalanceGains(kelvin:)`: Planck's law integrated against the CIE 1931 2-degree observer every 10 nm, converted XYZ to linear Display P3 and normalised on green relative to the 6500 K blackbody, so 6500 K is exactly (1, 1, 1).",
            "The input patch is a neutral card lit by a blackbody at each temperature, relative to 6500 K: illuminant RGB from the published CIE 1931 Planckian locus xy, divided by the 6500 K illuminant. That is not derived from ColorScience, so the check is not circular. A perfect white balance restores it to equal channels.",
            "",
            "| temperature | patch RGB (linear P3, G = 1) | app gains r / g / b | output RGB | channel spread (1/255) |",
            "| --- | --- | --- | --- | --- |"
        ]
        for entry in Self.kelvinReference {
            let illuminant = illuminantP3(x: entry.x, y: entry.y)
            let patch = (Float(illuminant.r / reference.r), Float(1), Float(illuminant.b / reference.b))
            let gains = ColorScience.whiteBalanceGains(kelvin: entry.kelvin)
            guard let image = ciPatch(patch.0, patch.1, patch.2) else {
                XCTFail("could not build a CoreImage patch")
                return
            }
            let filtered = PhotoLook.applyWhiteBalance(image, kelvin: entry.kelvin)
            guard let out = ciCentre(filtered, context: context) else {
                XCTFail("CoreImage returned no centre pixel at \(entry.kelvin) K")
                return
            }
            let spread = (max(out.0, max(out.1, out.2)) - min(out.0, min(out.1, out.2))) * 255
            lines.append(String(format: "| %.0f K | %.4f, %.4f, %.4f | %.4f / %.4f / %.4f | %.4f, %.4f, %.4f | %.3f |",
                                entry.kelvin, patch.0, patch.1, patch.2,
                                gains.red, gains.green, gains.blue,
                                out.0, out.1, out.2, spread))
            XCTAssertEqual(out.0, out.0, "finite output")
            XCTAssertLessThanOrEqual(spread, 1.0, "\(entry.kelvin) K neutral patch spread in 1/255 levels")
            XCTAssertEqual(out.1, 1.0, accuracy: 0.02, "\(entry.kelvin) K: gains are normalised on green")
        }
        PictureReport.section("White balance through CoreImage", lines.joined(separator: "\n"))
    }

    func testCoreImageLookDoesNotClipHighlightsOrLiftBlack() throws {
        let context = lumaCIContext()
        var lines: [String] = [
            "`PhotoLook.applyLook` (real CoreImage chain: 32-cube `CIColorCube` that applies saturation and blackbody-relative warmth and compresses chroma toward the pixel's luma to fit [0, 1], then `CIVignette` for standard, vivid and warm) through the CoreImage software renderer in the engine's working space. Inputs are display-encoded values, as the look receives them; values are read at the centre pixel of 5 x 5 patches.",
            ""
        ]
        let neutralLevels: [Float] = [0.0, 0.01, 0.02, 0.18, 0.5, 0.9, 0.98, 1.0]
        let colourPatches: [(name: String, r: Float, g: Float, b: Float)] = [
            ("red highlight", 1.0, 0.15, 0.05),
            ("yellow highlight", 1.0, 0.90, 0.10),
            ("green highlight", 0.10, 0.95, 0.25),
            ("blue highlight", 0.20, 0.40, 1.0),
            ("skin highlight", 0.98, 0.62, 0.45),
            ("saturated shadow", 0.08, 0.02, 0.10)
        ]
        lines.append("| look | black out (0 input) | max output | channels > 1.0 | channels flat at 1.0 | neutral 0.18 out | neutral 1.0 out | worst patch |")
        lines.append("| --- | --- | --- | --- | --- | --- | --- | --- |")
        for look in Look.allCases {
            var blackOut: Float = 0
            var neutral18: (Float, Float, Float) = (0, 0, 0)
            var neutralWhite: Float = 0
            var previousLevel: Float = -1
            var monotonic = true
            for level in neutralLevels {
                guard let image = ciPatch(level, level, level),
                      let out = ciCentre(PhotoLook.applyLook(image, look: look), context: context) else {
                    XCTFail("CoreImage returned no pixel for \(look.rawValue) at \(level)")
                    return
                }
                let outLevel = max(out.0, max(out.1, out.2))
                if level == 0 { blackOut = outLevel }
                if level == 0.18 { neutral18 = out }
                if level == 1.0 { neutralWhite = outLevel }
                if level > 0 && outLevel < previousLevel - 1e-4 { monotonic = false }
                if level > 0 { previousLevel = outLevel }
            }
            var maxOutput = neutralWhite
            var aboveOne = 0
            var flatAtOne = 0
            var worstName = "none"
            var worstValue: Float = 0
            for patch in colourPatches {
                guard let image = ciPatch(patch.r, patch.g, patch.b),
                      let out = ciCentre(PhotoLook.applyLook(image, look: look), context: context) else {
                    XCTFail("CoreImage returned no pixel for \(look.rawValue) on \(patch.name)")
                    return
                }
                let channels: [(Float, Float)] = [(out.0, patch.r), (out.1, patch.g), (out.2, patch.b)]
                for (value, input) in channels {
                    if value > 1.0001 { aboveOne += 1 }
                    if value >= 0.999 && input < 0.98 { flatAtOne += 1 }
                    if value > maxOutput {
                        maxOutput = value
                        worstName = patch.name
                        worstValue = value
                    }
                }
            }
            lines.append(String(format: "| %@ | %.4f | %.4f (%@ %.3f) | %d | %d | %.4f, %.4f, %.4f | %.4f | %@ |",
                                look.rawValue, blackOut, maxOutput, worstName, worstValue, aboveOne, flatAtOne,
                                neutral18.0, neutral18.1, neutral18.2, neutralWhite,
                                monotonic ? "ramp monotonic" : "RAMP NOT MONOTONIC"))
            XCTAssertTrue(monotonic, "\(look.rawValue): neutral ramp must rise")
            XCTAssertLessThan(blackOut, 1e-4, "\(look.rawValue): black must stay black")
            XCTAssertEqual(aboveOne, 0, "\(look.rawValue): no channel may pass 1.0")
            XCTAssertEqual(flatAtOne, 0, "\(look.rawValue): no channel may be held flat at 1.0")
            XCTAssertLessThanOrEqual(maxOutput, 1.0 + 1e-4, "\(look.rawValue): output above 1.0")
            XCTAssertGreaterThanOrEqual(neutralWhite, 0.999, "\(look.rawValue): white must stay white")
            if look == .warm {
                XCTAssertGreaterThan(neutral18.0, neutral18.2, "warm must warm a neutral patch: red above blue")
            } else {
                XCTAssertEqual(neutral18.0, neutral18.2, accuracy: 1e-3, "\(look.rawValue): neutral 0.18 must stay neutral")
            }
        }
        lines.append("")
        lines.append("Clip = a channel above 1.0 or held flat at 1.0 for an input below 0.98. Black lift = output above 0 at a 0 input. Non-warm looks must keep neutral 0.18 neutral; warm must raise red above blue.")
        PictureReport.section("Look through CoreImage", lines.joined(separator: "\n"))
    }
}
#endif
#endif
