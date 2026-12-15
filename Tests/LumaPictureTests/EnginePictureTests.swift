#if canImport(Metal)
import XCTest
import Foundation
import Metal
#if canImport(CoreImage)
import CoreImage
import CoreGraphics
#endif
@testable import LumaMath

/// Light helpers shared by the kernel tests.
func lumaRow(_ plane: Plane, row: Int) -> [Float] {
    (0..<plane.width).map { luma(plane.pixels[row * plane.width + $0]) }
}

/// Hue in degrees (0 to 360), HSV saturation and value of a pixel.
func hsv(_ pixel: Pixel) -> (hue: Float, saturation: Float, value: Float) {
    let r = pixel.x, g = pixel.y, b = pixel.z
    let maxc = max(r, max(g, b))
    let minc = min(r, min(g, b))
    let delta = maxc - minc
    var hue: Float = 0
    if delta > 1e-7 {
        if maxc == r {
            hue = 60 * ((g - b) / delta)
        } else if maxc == g {
            hue = 60 * ((b - r) / delta + 2)
        } else {
            hue = 60 * ((r - g) / delta + 4)
        }
        if hue < 0 { hue += 360 }
    }
    return (hue, maxc > 1e-7 ? delta / maxc : 0, maxc)
}

/// Signed smallest difference between two hues, in degrees.
func hueDifference(_ a: Float, _ b: Float) -> Float {
    var delta = a - b
    while delta > 180 { delta -= 360 }
    while delta < -180 { delta += 360 }
    return delta
}

/// Checkerboard in linear light. `cell` is the square size in pixels.
func checkerboard(size: Int, cell: Int, dark: Float, bright: Float) -> Plane {
    Plane(width: size, height: size) { x, y in
        let isDark = ((x / cell) + (y / cell)) % 2 == 0
        return Pixel(repeating: isDark ? dark : bright)
    }
}

/// The picture check on the real engine kernels and the shared tuning.
///
/// Luma/Engine/Shaders.metal is compiled at run time on the machine's Metal
/// device, then the real kernels run on synthetic frames. Every parameter comes
/// from `PhotoTuning`, the same functions the engine calls. No GPU means a
/// clean skip and a line in the report; nothing is faked.
final class EnginePictureTests: XCTestCase {
    static var device: MTLDevice?
    static var library: MTLLibrary?
    static var unavailable = "not tried"
    static var pipelines: [String: MTLComputePipelineState] = [:]

    override class func setUp() {
        super.setUp()
        guard let device = MTLCreateSystemDefaultDevice() ?? MTLCopyAllDevices().first else {
            unavailable = "this machine has no Metal device"
            PictureReport.section("Setup", "Metal device: none (\(unavailable)).\nAll kernel tests were skipped; no GPU number in this report is invented.")
            return
        }
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Luma/Engine/Shaders.metal")
        guard let text = try? String(contentsOf: source, encoding: .utf8) else {
            unavailable = "could not read \(source.path)"
            PictureReport.section("Setup", "Metal device: \(device.name).\nShaders could not be read: \(unavailable). Kernel tests skipped.")
            return
        }
        do {
            let library = try device.makeLibrary(source: text, options: nil)
            self.device = device
            self.library = library
            unavailable = ""
            PictureReport.section("Setup", "Metal device: \(device.name)\nShaders: Luma/Engine/Shaders.metal, compiled at run time.\nKernels run here: luma_demosaic, luma_flat_field, luma_fuse, luma_tonemap, luma_stack, luma_stack4, luma_stack3, luma_combine, luma_lighten, luma_denoise, luma_detail, luma_skin.\nTuning: every parameter comes from PhotoTuning (LumaMath), the same functions LumaEngine calls.\nCoreImage software renderer, when available: look and white balance stages, horizon rotation.")
        } catch {
            unavailable = "the shaders did not compile: \(error.localizedDescription)"
            PictureReport.section("Setup", "Metal device: \(device.name).\nShaders failed to compile: \(error.localizedDescription). Kernel tests skipped.")
        }
    }

    override class func tearDown() {
        PictureReport.section("What this check does not cover", [
            "luma_demosaic is checked on synthetic RGGB mosaics with identity white balance and colour matrix: a real DNG layout, its colour matrix and its black and white levels are not tested, and no real phone RAW was demosaiced here.",
            "luma_fuse and luma_lighten are checked on three synthetic 10-bit frames at -2, 0 and +2 EV with gains from PhotoTuning.exposureGain (4, 1, 0.25): real bracketed captures, their real shutter and ISO metadata and 14-bit linear frames are not tested; luma_lighten is checked on three frames, not seven, and with no motion between frames.",
            "applyLook is checked on neutral ramps and six flat colour patches through the CoreImage software renderer, not on a photograph and not on the phone GPU; the 32-cube interpolation between lattice points is not measured against a continuous curve.",
            "White balance through CIColorMatrix is checked on a neutral card built from published CIE Planckian xy, not on a grey card photographed under measured light; the camera's own sensor colour gains are not modelled.",
            "Alignment, HEIF encode and EXIF: outside this bench.",
            "luma_flat_field is checked on a synthetic luminance vignette. A real lens calibration file from a phone is not tested, and the kernel applies one luminance gain per pixel plus a constant colour gain: a colour vignette that varies per channel across the frame is not corrected.",
            "luma_skin is checked on flat synthetic skin patches, not on faces in a photograph.",
            "Horizon rotation is checked on a synthetic tilted edge with a CoreImage software renderer: not a real photo and not the phone GPU.",
            "The detail layers in this bench come from the bench's own Gaussian blur with the PhotoTuning sigmas; the engine uses CIGaussianBlur with the same radii.",
            "The GPU kernels ran on the CI machine's Metal device; a phone GPU may differ in the last bits."
        ].map { "- " + $0 }.joined(separator: "\n"))
        super.tearDown()
    }
}
#endif
