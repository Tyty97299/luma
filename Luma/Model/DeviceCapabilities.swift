import AVFoundation
import Foundation

/// What this iPhone can really do, asked of AVFoundation at runtime.
/// Nothing here is guessed from the model name.
struct DeviceCapabilities {
    var hasCamera = false
    var hasRaw = false
    var hasFlash = false
    var hasTorch = false
    var supportsManualExposure = false
    var supportsManualFocus = false
    var supportsManualWhiteBalance = false
    var supportsExposureBias = false
    var supportsHDRBracket = false
    var supportsNightStack = false
    var lenses: [String] = []
    var maxPhotoWidth = 0
    var maxPhotoHeight = 0
    var maxZoom: Double = 1
    var minISO: Float = 0
    var maxISO: Float = 0
    var slowestShutter: Double = 0

    var maxPhotoText: String {
        maxPhotoWidth > 0 ? "\(maxPhotoWidth) x \(maxPhotoHeight)" : "Unknown"
    }

    var maxMegapixelText: String {
        guard maxPhotoWidth > 0 else { return "—" }
        return String(format: "%.1f MP", Double(maxPhotoWidth * maxPhotoHeight) / 1_000_000)
    }

    /// How the largest frame is produced on this phone.
    var resolutionSource: String {
        if hasRaw && maxPhotoWidth >= 4000 {
            return "Luma develops the RAW frame itself. The device also offers a larger Apple-processed frame."
        }
        if hasRaw {
            return "Luma develops the RAW frame itself, at the RAW size."
        }
        return "No RAW format on this phone. Luma develops the device's processed frame as its source."
    }

    /// The lines shown on the Settings screen. Every line is measured, not assumed.
    var lines: [(String, String, Bool)] {
        [
            ("Camera", hasCamera ? "Ready" : "Not available", hasCamera),
            ("Bayer RAW (DNG)", hasRaw ? "Available" : "Not offered by this iPhone", hasRaw),
            ("Largest frame", maxPhotoWidth > 0 ? "\(maxPhotoText) · \(maxMegapixelText)" : "—", maxPhotoWidth > 0),
            ("Manual ISO and shutter", supportsManualExposure ? "Available" : "Not available", supportsManualExposure),
            ("Manual focus", supportsManualFocus ? "Available" : "Not available", supportsManualFocus),
            ("Manual white balance", supportsManualWhiteBalance ? "Available" : "Not available", supportsManualWhiteBalance),
            ("Exposure compensation", supportsExposureBias ? "Available" : "Not available", supportsExposureBias),
            ("Exposure bracket (HDR)", supportsHDRBracket ? "3 frames, merged by Luma" : "Not available", supportsHDRBracket),
            ("Night stack", supportsNightStack ? "Up to 5 frames" : "Not available", supportsNightStack),
            ("Flash", hasFlash ? "Available" : "Not on this camera", hasFlash),
            ("Torch", hasTorch ? "Available" : "Not on this camera", hasTorch),
            ("Lenses", lenses.isEmpty ? "—" : lenses.joined(separator: " · "), lenses.isEmpty == false),
            ("ISO range", maxISO > 0 ? "\(Int(minISO))–\(Int(maxISO))" : "—", maxISO > 0),
            ("Zoom", String(format: "up to %.1fx", maxZoom), maxZoom > 1)
        ]
    }

    static func measure(device: AVCaptureDevice?, photoOutput: AVCapturePhotoOutput?) -> DeviceCapabilities {
        var caps = DeviceCapabilities()
        guard let device else { return caps }
        caps.hasCamera = true
        caps.hasFlash = device.hasFlash
        caps.hasTorch = device.hasTorch
        caps.supportsManualExposure = device.isExposureModeSupported(.custom)
        caps.supportsManualFocus = device.isFocusModeSupported(.locked)
        caps.supportsManualWhiteBalance = device.isWhiteBalanceModeSupported(.locked)
        caps.supportsExposureBias = device.minExposureTargetBias < device.maxExposureTargetBias
        caps.supportsHDRBracket = caps.supportsManualExposure
        caps.supportsNightStack = caps.supportsManualExposure && device.activeFormat.maxExposureDuration.seconds >= 0.4
        caps.hasRaw = (photoOutput?.availableRawPhotoPixelFormatTypes.isEmpty == false)
        caps.maxZoom = Double(device.maxAvailableVideoZoomFactor)
        caps.minISO = device.activeFormat.minISO
        caps.maxISO = device.activeFormat.maxISO
        caps.slowestShutter = device.activeFormat.maxExposureDuration.seconds

        if let largest = device.activeFormat.supportedMaxPhotoDimensions
            .max(by: { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }) {
            caps.maxPhotoWidth = Int(largest.width)
            caps.maxPhotoHeight = Int(largest.height)
        }
        return caps
    }
}
