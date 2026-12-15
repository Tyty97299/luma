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
    // MARK: - 8. Skin protection on synthetic skin patches

    func testSkinProtectionHoldsHueOnSyntheticSkin() throws {
        let (device, _) = try requireGPU()
        let tones: [(name: String, colour: Pixel, isSkin: Bool)] = [
            ("light skin", Pixel(0.80, 0.62, 0.52), true),
            ("medium skin", Pixel(0.65, 0.45, 0.35), true),
            ("deep skin", Pixel(0.40, 0.26, 0.20), true),
            ("warm red-leaning skin", Pixel(0.95, 0.60, 0.45), true),
            ("neutral grey (control)", Pixel(0.62, 0.62, 0.62), false),
            ("blue sky (control)", Pixel(0.35, 0.55, 0.85), false)
        ]
        let strength = PhotoTuning.skinStrength
        var lines: [String] = [
            "luma_skin at strength \(String(format: "%.2f", strength)) (PhotoTuning.skinStrength) on 16 x 16 display-encoded patches; hue is HSV hue in degrees, luma is Rec. 709.",
            "",
            "| patch | input RGB | mask (from measured saturation drop) | hue before -> after (change) | saturation before -> after | luma before -> after | red clamp (luma + 0.20) |",
            "| --- | --- | --- | --- | --- | --- | --- |"
        ]
        for tone in tones {
            let frame = Plane.flat(width: 16, height: 16, tone.colour)
            let out = try skin(frame, strength: strength, device: device)
            let pixel = out.pixels[8 * 16 + 8]
            let before = hsv(tone.colour)
            let after = hsv(pixel)
            let delta = hueDifference(after.hue, before.hue)
            let lumaBefore = luma(tone.colour)
            let lumaAfter = luma(pixel)
            let mask = before.saturation > 1e-4 ? (1 - after.saturation / before.saturation) / (strength * 0.22) : 0
            let clampLimit = lumaBefore + 0.20
            let clampText: String
            if before.saturation > 1e-4, pixel.x > clampLimit - 1e-4, tone.colour.x * (1 - strength * 0.22 * mask) + lumaBefore * strength * 0.22 * mask > clampLimit + 1e-4 {
                clampText = "fired"
            } else if tone.colour.x > clampLimit {
                clampText = "holding"
            } else {
                clampText = "not reached"
            }
            lines.append(String(format: "| %@ | (%.2f, %.2f, %.2f) | %@ | %.2f -> %.2f (%+.2f deg) | %.4f -> %.4f | %.4f -> %.4f | %@ |", tone.name, tone.colour.x, tone.colour.y, tone.colour.z, before.saturation > 1e-4 ? String(format: "%.3f", mask) : "-", before.hue, after.hue, delta, before.saturation, after.saturation, lumaBefore, lumaAfter, clampText))
            if tone.isSkin && tone.name != "warm red-leaning skin" {
                XCTAssertLessThan(abs(delta), 0.5, "\(tone.name): hue must be held")
                XCTAssertLessThan(abs(lumaAfter - lumaBefore), 0.003, "\(tone.name): luma must be held")
                XCTAssertGreaterThan(mask, 0.3, "\(tone.name)")
                XCTAssertLessThan(after.saturation, before.saturation, "\(tone.name): chroma lowers")
            }
            if tone.name == "warm red-leaning skin" {
                // The red clamp fires on a red that sits far above its luma.
                XCTAssertGreaterThan(tone.colour.x, clampLimit, "the patch must reach the clamp")
                XCTAssertLessThanOrEqual(pixel.x, clampLimit + 0.002, "red clamp holds")
                XCTAssertGreaterThan(delta, 0.5, "the clamp moves hue")
                XCTAssertLessThan(delta, 3.0)
                XCTAssertLessThan(lumaAfter, lumaBefore)
            }
            if !tone.isSkin {
                XCTAssertEqual(Double(pixel.x), Double(tone.colour.x), accuracy: 0.003, "\(tone.name): untouched")
                XCTAssertEqual(Double(pixel.y), Double(tone.colour.y), accuracy: 0.003, "\(tone.name): untouched")
                XCTAssertEqual(Double(pixel.z), Double(tone.colour.z), accuracy: 0.003, "\(tone.name): untouched")
            }
        }
        lines.append("")
        lines.append("reading: on the three skin tones luma_skin mixes the colour toward its own luma, so hue is held (change at most 0.06 deg, below what an eye can see) and luma is held; saturation falls with the mask (light and medium about 15% at strength 0.85, deep about 9% because its mask is lower). On the warm red-leaning patch the red clamp (r <= luma + 0.20) fires: it moves the hue by about +1.6 deg and lowers luma by 0.007. Neutral grey and blue sky are untouched (mask 0).")
        PictureReport.section("Skin protection (synthetic skin patches)", lines.joined(separator: "\n"))
    }
}
#endif
