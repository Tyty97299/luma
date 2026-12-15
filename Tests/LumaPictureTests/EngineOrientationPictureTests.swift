#if canImport(ImageIO) && canImport(CoreImage) && canImport(UniformTypeIdentifiers)
import XCTest
import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import LumaMath

/// Orientation end to end on synthetic sensor-native frames: all four
/// interface orientations, with and without straightening. The engine's own
/// `OrientationMath.plan` and `OrientationMath.uprightImage` are used, then the
/// result goes through `PhotoEncoder.writeHEIF` and the real ImageIO decoder.
final class EngineOrientationPictureTests: XCTestCase {
    private let sensorWidth = 480
    private let sensorHeight = 360
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    /// Canonical upright quadrants: top-left red, top-right green, bottom-left
    /// blue, bottom-right yellow. Any wrong turn or flip breaks at least two.
    private func quadrantColor(ux: Double, uy: Double) -> (UInt8, UInt8, UInt8) {
        if uy >= 0 { return ux < 0 ? (210, 40, 40) : (40, 190, 60) }
        return ux < 0 ? (40, 70, 210) : (220, 200, 40)
    }

    private func horizonColor(uy: Double) -> (UInt8, UInt8, UInt8) {
        let value: UInt8 = uy >= 0 ? 220 : 40
        return (value, value, value)
    }

    /// Authors a sensor-native frame such that applying the clockwise rotation
    /// `orientation.videoRotationAngle + tilt` recovers the upright scene.
    private func makeSensorImage(orientation: CaptureOrientation,
                                 tiltDegrees: Double,
                                 quadrants: Bool) -> CGImage? {
        let phi = (orientation.videoRotationAngle + tiltDegrees) * .pi / 180
        let c = cos(phi)
        let s = sin(phi)
        let width = sensorWidth
        let height = sensorHeight
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<height {
            let sy = Double(height) / 2 - Double(row) - 0.5
            let sxBase = -Double(width) / 2 + 0.5
            for x in 0..<width {
                let sx = sxBase + Double(x)
                // CoreImage rotates content by -phi; a sensor point maps to
                // upright coordinates u = R(-phi) * s.
                let ux = c * sx + s * sy
                let uy = -s * sx + c * sy
                let color = quadrants ? quadrantColor(ux: ux, uy: uy) : horizonColor(uy: uy)
                let index = (row * width + x) * 4
                bytes[index] = color.0
                bytes[index + 1] = color.1
                bytes[index + 2] = color.2
                bytes[index + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: colorSpace,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private func renderImage(_ image: CIImage, context: CIContext) -> CGImage? {
        let extent = image.extent.integral
        return context.createCGImage(image, from: extent, format: .RGBA8, colorSpace: colorSpace)
    }

    /// Top-first RGBA8 bitmap of a CGImage, as drawn for display.
    private func bitmap(of image: CGImage) -> [UInt8]? {
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &bytes, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return bytes
    }

    private func pixel(_ bytes: [UInt8], width: Int, x: Int, y: Int) -> (Int, Int, Int) {
        let index = (y * width + x) * 4
        return (Int(bytes[index]), Int(bytes[index + 1]), Int(bytes[index + 2]))
    }

    private func colorClose(_ a: (Int, Int, Int), _ b: (Int, Int, Int), tolerance: Int = 55) -> Bool {
        abs(a.0 - b.0) <= tolerance && abs(a.1 - b.1) <= tolerance && abs(a.2 - b.2) <= tolerance
    }

    private func quadrantFailure(_ bytes: [UInt8], width: Int, height: Int) -> String? {
        let expected: [(String, (Int, Int, Int), Int, Int)] = [
            ("top-left", (210, 40, 40), width / 4, height / 4),
            ("top-right", (40, 190, 60), width * 3 / 4, height / 4),
            ("bottom-left", (40, 70, 210), width / 4, height * 3 / 4),
            ("bottom-right", (220, 200, 40), width * 3 / 4, height * 3 / 4)
        ]
        for (name, color, x, y) in expected {
            let actual = pixel(bytes, width: width, x: x, y: y)
            if !colorClose(actual, color) {
                return "\(name) \(actual) != \(color)"
            }
        }
        return nil
    }

    /// Fits the bright-to-dark horizon boundary row against column and returns
    /// the absolute tilt in degrees. Rows are top first.
    private func boundaryTilt(_ bytes: [UInt8], width: Int, height: Int) -> Double {
        let mid = 130.0
        var xs: [Double] = []
        var ys: [Double] = []
        for x in 8..<(width - 8) {
            var previous = Double(bytes[x * 4])
            for row in 1..<height {
                let value = Double(bytes[(row * width + x) * 4])
                if previous >= mid, value < mid, previous != value {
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

    private func savedWidth(_ source: CGImageSource) -> Int? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        return (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
    }

    private func savedHeight(_ source: CGImageSource) -> Int? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        return (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
    }

    private func savedOrientation(_ source: CGImageSource) -> Int {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let value = properties[kCGImagePropertyOrientation] as? NSNumber else { return 1 }
        return value.intValue
    }

    func testAllFourOrientationsWithAndWithoutStraightening() throws {
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let cases: [(String, Double, Bool)] = [
            ("level", 0, true),
            ("+3° straightened", 3, true),
            ("-3° straightened", -3, true),
            ("+3° switch off", 3, false)
        ]
        let levels: [(CaptureOrientation, Double)] = [
            (.portrait, 0),
            (.landscapeLeft, 90),
            (.landscapeRight, -90),
            (.portraitUpsideDown, 180)
        ]
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-orientation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        var rows: [String] = []
        var failures: [String] = []
        var renderedCount = 0

        for (orientation, levelRoll) in levels {
            for (index, item) in cases.enumerated() {
                let (name, tilt, straightenEnabled) = item
                let rawRoll = levelRoll + tilt
                let plan = OrientationMath.plan(orientation: orientation,
                                                sensorWidth: sensorWidth,
                                                sensorHeight: sensorHeight,
                                                rawRollDegrees: rawRoll,
                                                straightenEnabled: straightenEnabled)
                let label = "\(orientation.rawValue) \(name)"

                guard let sensor = makeSensorImage(orientation: orientation, tiltDegrees: tilt, quadrants: true) else {
                    failures.append("\(label): could not author sensor frame")
                    continue
                }
                let source = CIImage(cgImage: sensor)
                let transformed = OrientationMath.uprightImage(source, plan: plan)
                guard let upright = renderImage(transformed, context: context),
                      upright.width == plan.width, upright.height == plan.height else {
                    failures.append("\(label): upright dimensions do not match plan \(plan.width) x \(plan.height)")
                    continue
                }

                let url = folder.appendingPathComponent("orientation-\(orientation.rawValue)-\(index).heic")
                let metadata = PhotoNoteMetadata(iso: 100, exposureSeconds: 1.0 / 125.0,
                                                 focalLengthMM: 6.86, lensName: "synthetic",
                                                 modeTitle: "Photo", orientation: 1)
                do {
                    try PhotoEncoder.writeHEIF(upright, to: url, metadata: metadata)
                } catch {
                    failures.append("\(label): HEIF write failed")
                    continue
                }
                guard let imageSource = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let decoded = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
                    failures.append("\(label): HEIF read failed")
                    continue
                }
                let fileWidth = savedWidth(imageSource)
                let fileHeight = savedHeight(imageSource)
                let fileOrientation = savedOrientation(imageSource)
                guard decoded.width == plan.width, decoded.height == plan.height,
                      fileWidth == plan.width, fileHeight == plan.height, fileOrientation == 1 else {
                    failures.append("\(label): saved \(String(describing: fileWidth)) x \(String(describing: fileHeight)) orientation \(fileOrientation), plan \(plan.width) x \(plan.height), expected orientation 1")
                    continue
                }
                guard let pixels = bitmap(of: decoded) else {
                    failures.append("\(label): could not read saved pixels")
                    continue
                }
                if let failure = quadrantFailure(pixels, width: decoded.width, height: decoded.height) {
                    failures.append("\(label): visible corners wrong: \(failure)")
                    continue
                }

                // Measure the horizon on a separate grayscale scene authored
                // for the same orientation and tilt.
                var residualText = "n/a"
                if let horizonSensor = makeSensorImage(orientation: orientation, tiltDegrees: tilt, quadrants: false) {
                    let horizonImage = OrientationMath.uprightImage(CIImage(cgImage: horizonSensor), plan: plan)
                    if let rendered = renderImage(horizonImage, context: context),
                       let horizonBytes = bitmap(of: rendered) {
                        let residual = boundaryTilt(horizonBytes, width: rendered.width, height: rendered.height)
                        residualText = String(format: "%.2f°", residual)
                        if straightenEnabled, abs(tilt) >= 3 {
                            if residual > 0.8 { failures.append("\(label): residual horizon tilt \(residualText)") }
                        } else if !straightenEnabled, abs(tilt) >= 3 {
                            if abs(residual - abs(tilt)) > 0.8 { failures.append("\(label): unstraightened tilt \(residualText), expected \(abs(tilt))°") }
                        } else if residual > 0.8 {
                            failures.append("\(label): level frame tilted \(residualText)")
                        }
                    }
                }
                renderedCount += 1
                let rotation = String(format: "%.0f°", plan.clockwiseDegrees)
                rows.append("| \(label) | \(Int(orientation.videoRotationAngle))° | \(rotation) | \(plan.width) x \(plan.height) | \(String(describing: fileWidth)) x \(String(describing: fileHeight)), EXIF \(fileOrientation) | 4/4 OK | \(String(format: "%.1f", abs(tilt)))° -> \(residualText) |")
            }
        }

        let report = ([
            "All four interface orientations through `OrientationMath.plan` -> `OrientationMath.uprightImage` (one rotation) -> `PhotoEncoder.writeHEIF` (EXIF orientation 1) -> ImageIO decode. Synthetic sensor frames: \(sensorWidth) x \(sensorHeight). Visible result checks the four upright quadrant colours after reading the saved file back; residual is the fitted horizon tilt after the engine transform. Preview angle is the same `videoRotationAngle` sent to the preview layer and capture connections.",
            "",
            "| case | preview angle | pixels rotated clockwise | saved pixels | file read back | visible corners | horizon tilt authored -> after |",
            "| --- | --- | --- | --- | --- | --- | --- |"
        ] + rows + [
            "",
            "- Cases measured: \(renderedCount) of \(levels.count * cases.count). Failures: \(failures.isEmpty ? "none" : failures.joined(separator: "; ")).",
            "- A wrong turn, a double turn, or a flip changes the quadrant colours or the saved dimensions; a forgotten straightening leaves about 3° of tilt.",
            "- This bench starts from synthetic sensor-native pixels. It does not run the camera, the preview layer or a physical device; those remain a device check."
        ]).joined(separator: "\n")
        PictureReport.section("Orientation and straightening", report)

        XCTAssertEqual(renderedCount, levels.count * cases.count, "some orientation cases did not run")
        XCTAssertTrue(failures.isEmpty, "Orientation failures: \(failures.joined(separator: "; ")); see report")
    }
}
#endif
