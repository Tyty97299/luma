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
    // MARK: - 9. Horizon rotation on a synthetic tilted edge

#if canImport(CoreImage)
    /// Builds a 240 x 180 RGBA8 frame with a hard horizon through the centre,
    /// tilted so that it rises to the right by `roll` degrees in CoreImage
    /// coordinates (y up). Rows are written top first, as a CGImage holds them.
    private func tiltedHorizonImage(width: Int, height: Int, roll: Double, dark: UInt8, bright: UInt8) -> CGImage? {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        let slope = tan(roll * .pi / 180)
        for row in 0..<height {
            let y = Double(height - row) - 0.5
            for column in 0..<width {
                let x = Double(column) + 0.5
                let lineY = Double(height) / 2 + slope * (x - Double(width) / 2)
                let value = y > lineY ? bright : dark
                let index = (row * width + column) * 4
                bytes[index] = value
                bytes[index + 1] = value
                bytes[index + 2] = value
                bytes[index + 3] = 255
            }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private func renderBitmap(_ image: CIImage, width: Int, height: Int, context: CIContext) -> [UInt8] {
        var bitmap = [UInt8](repeating: 0, count: width * height * 4)
        bitmap.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            context.render(image, toBitmap: base, rowBytes: width * 4,
                           bounds: CGRect(x: 0, y: 0, width: width, height: height),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        }
        return bitmap
    }

    /// Fits the dark-to-bright boundary row as a function of column and returns
    /// the absolute tilt in degrees. The bitmap row order does not matter: only
    /// the magnitude of the slope is used.
    private func boundaryTilt(bitmap: [UInt8], width: Int, height: Int) -> Double {
        let mid = 0.35 * 255
        var xs: [Double] = []
        var ys: [Double] = []
        for x in 5..<(width - 5) {
            var previous = Double(bitmap[x * 4])
            for row in 1..<height {
                let value = Double(bitmap[(row * width + x) * 4])
                if (previous - mid) * (value - mid) <= 0, previous != value {
                    let fraction = (mid - previous) / (value - previous)
                    xs.append(Double(x))
                    ys.append(Double(row - 1) + fraction)
                    break
                }
                previous = value
            }
        }
        guard xs.count > 10 else { return 999 }
        let meanX = xs.reduce(0, +) / Double(xs.count)
        let meanY = ys.reduce(0, +) / Double(ys.count)
        var numerator = 0.0
        var denominator = 0.0
        for (x, y) in zip(xs, ys) {
            numerator += (x - meanX) * (y - meanY)
            denominator += (x - meanX) * (x - meanX)
        }
        guard denominator > 0 else { return 999 }
        return abs(atan(numerator / denominator) * 180 / .pi)
    }

    func testHorizonRotationMakesATiltedRampUpright() throws {
        let width = 240
        let height = 180
        let darkValue: UInt8 = 26
        let brightValue: UInt8 = 153
        let darkLevel = Float(darkValue) / 255
        let brightLevel = Float(brightValue) / 255
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let rolls: [Double] = [3.0, 4.0, -4.0, 5.0, 8.0]
        var lines: [String] = [
            "synthetic tilted hard horizon: 240 x 180, 0.10 below the line and 0.60 above, through the frame centre at the roll angle. Engine path: GeometryMath.straightenDecision -> CIImage.transformed(rotationAngle:) -> centred crop (plan.width x plan.height) -> translate; rendered with a CoreImage software renderer.",
            "",
            "| roll (deg) | rotation applied (deg) | upright crop | share of frame kept | horizon tilt before -> after | pixels outside 0.05...0.65 | alpha < 250 interior / border | min alpha | corner luma range |",
            "| --- | --- | --- | --- | --- | --- | --- | --- | --- |"
        ]
        for roll in rolls {
            guard let source = tiltedHorizonImage(width: width, height: height, roll: roll, dark: darkValue, bright: brightValue) else {
                XCTFail("could not build the tilted source frame")
                continue
            }
            let ciSource = CIImage(cgImage: source)
            let beforeBitmap = renderBitmap(ciSource, width: width, height: height, context: context)
            let beforeTilt = boundaryTilt(bitmap: beforeBitmap, width: width, height: height)
            XCTAssertEqual(beforeTilt, abs(roll), accuracy: 0.15, "source frame must be tilted by the roll")

            let decision = GeometryMath.straightenDecision(rollDegrees: roll, width: width, height: height, enabled: true)
            guard case .rotate(let plan) = decision else {
                XCTFail("roll \(roll) must rotate")
                continue
            }
            // The engine's rotation, crop and translate, line for line.
            let radians = plan.rotationDegrees * .pi / 180
            let rotated = ciSource.transformed(by: CGAffineTransform(rotationAngle: CGFloat(radians)))
            let centre = CGPoint(x: rotated.extent.midX, y: rotated.extent.midY)
            let rect = CGRect(x: (centre.x - CGFloat(plan.width) / 2).rounded(),
                              y: (centre.y - CGFloat(plan.height) / 2).rounded(),
                              width: CGFloat(plan.width),
                              height: CGFloat(plan.height))
            let upright = rotated.cropped(to: rect)
                .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
            let bitmap = renderBitmap(upright, width: plan.width, height: plan.height, context: context)
            let afterTilt = boundaryTilt(bitmap: bitmap, width: plan.width, height: plan.height)

            var outside = 0
            var interiorTransparent = 0
            var borderTransparent = 0
            var minimumAlpha: UInt8 = 255
            for row in 0..<plan.height {
                for column in 0..<plan.width {
                    let index = (row * plan.width + column) * 4
                    let value = Float(bitmap[index]) / 255
                    let alpha = bitmap[index + 3]
                    minimumAlpha = min(minimumAlpha, alpha)
                    if value < 0.05 || value > 0.65 { outside += 1 }
                    if alpha < 250 {
                        // Resampling on the outermost pixel of the crop can
                        // leave alpha a little under 250; a rotated-corner wedge
                        // would show as transparent pixels inside the border.
                        if row == 0 || column == 0 || row == plan.height - 1 || column == plan.width - 1 {
                            borderTransparent += 1
                        } else {
                            interiorTransparent += 1
                        }
                    }
                }
            }
            var cornerMin: Float = 1
            var cornerMax: Float = 0
            for (cx, cy) in [(4, 4), (plan.width - 9, 4), (4, plan.height - 9), (plan.width - 9, plan.height - 9)] {
                for row in cy..<(cy + 5) {
                    for column in cx..<(cx + 5) {
                        let value = Float(bitmap[(row * plan.width + column) * 4]) / 255
                        cornerMin = min(cornerMin, value)
                        cornerMax = max(cornerMax, value)
                    }
                }
            }
            let share = Double(plan.width * plan.height) / Double(width * height) * 100
            lines.append(String(format: "| %.1f | %.1f | %d x %d | %.1f%% | %.2f -> %.2f deg | %d | %d / %d | %d | %.2f...%.2f |", roll, plan.rotationDegrees, plan.width, plan.height, share, beforeTilt, afterTilt, outside, interiorTransparent, borderTransparent, minimumAlpha, cornerMin, cornerMax))
            XCTAssertEqual(plan.rotationDegrees, -roll, accuracy: 1e-9)
            let crop = GeometryMath.uprightCrop(width: width, height: height, rollDegrees: roll)
            XCTAssertEqual(plan.width, crop.width)
            XCTAssertEqual(plan.height, crop.height)
            XCTAssertLessThanOrEqual(afterTilt, 0.15, "roll \(roll): the horizon must be upright")
            XCTAssertEqual(outside, 0, "roll \(roll): no pixel from a rotated corner or outside the source")
            XCTAssertEqual(interiorTransparent, 0, "roll \(roll): every interior pixel keeps full alpha")
            XCTAssertLessThanOrEqual(borderTransparent, 12, "roll \(roll): only isolated resampling pixels on the border")
            XCTAssertGreaterThanOrEqual(minimumAlpha, 128, "roll \(roll): no transparent wedge")
            XCTAssertGreaterThan(cornerMin, darkLevel - 0.06, "roll \(roll): corners keep scene content")
            XCTAssertLessThan(cornerMax, brightLevel + 0.06, "roll \(roll): corners keep scene content")
        }
        lines.append("")
        lines.append("reading: the engine's rotation and crop bring every roll back to a horizontal horizon (worst residual tilt in the table) and the crop is the GeometryMath.uprightCrop rectangle. The four corners of the crop contain real scene values (dark 0.10 or bright 0.60, never a black or transparent wedge): the rotated corners of the source fall outside the crop by construction. Inside the crop every pixel is opaque; a few pixels on the very outer edge (the count and the minimum alpha are in the table) read alpha slightly below 250 from resampling, never a transparent wedge, and no corner is cut. What it costs: the crop keeps the stated share of the frame (about 85% at 4 degrees, less at 8).")
        PictureReport.section("Horizon rotation (synthetic tilted edge)", lines.joined(separator: "\n"))
    }
#endif
}
#endif
