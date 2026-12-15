import AVFoundation
import CoreGraphics
import Foundation
import QuartzCore

/// Builds the live luminance histogram, keeps the pre-capture frames, and draws
/// the cinema overlays. All of it runs away from the main thread.
final class HistogramAnalyzer: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    /// Called on the main thread, at most a few times a second.
    var onHistogram: (@MainActor @Sendable ([Float], Float) -> Void)?
    /// Called on the metadata queue for every kept preview frame.
    var onFrame: ((CVPixelBuffer, TimeInterval) -> Void)?
    /// Called on the main thread when a new overlay image is ready.
    var onOverlay: (@MainActor @Sendable (CGImage?) -> Void)?

    private let bins = 64
    private var lastEmit = Date.distantPast
    private var lastFrame = Date.distantPast
    private var lastOverlay = Date.distantPast
    private let modeLock = NSLock()
    private var overlayMode: CinemaOverlay = .off

    func setOverlay(_ mode: CinemaOverlay) {
        modeLock.lock()
        overlayMode = mode
        modeLock.unlock()
        if mode == .off, let callback = onOverlay {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { callback(nil) }
            }
        }
    }

    private var currentOverlay: CinemaOverlay {
        modeLock.lock()
        defer { modeLock.unlock() }
        return overlayMode
    }

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now = Date()
        let mode = currentOverlay

        if now.timeIntervalSince(lastFrame) > 0.10 {
            lastFrame = now
            onFrame?(buffer, CACurrentMediaTime())
        }

        let wantsOverlay = mode != .off && now.timeIntervalSince(lastOverlay) > 0.12
        let wantsHistogram = now.timeIntervalSince(lastEmit) > 0.12
        guard wantsOverlay || wantsHistogram else { return }

        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }

        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let stepX = max(1, width / 96)
        let stepY = max(1, height / 72)

        var histogram = [Float](repeating: 0, count: bins)
        var total: Float = 0
        var count: Int = 0
        let pixels = base.assumingMemoryBound(to: UInt8.self)

        var y = 0
        while y < height {
            let row = pixels + y * stride
            var x = 0
            while x < width {
                let offset = x * 4
                let b = Float(row[offset])
                let g = Float(row[offset + 1])
                let r = Float(row[offset + 2])
                let luma = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
                let index = min(bins - 1, max(0, Int(luma * Float(bins - 1))))
                histogram[index] += 1
                total += luma
                count += 1
                x += stepX
            }
            y += stepY
        }

        if wantsHistogram {
            lastEmit = now
            let peak = histogram.max() ?? 1
            let normalised = peak > 0 ? histogram.map { $0 / peak } : histogram
            let mean = count > 0 ? total / Float(count) : 0
            if let callback = onHistogram {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { callback(normalised, mean) }
                }
            }
        }

        if wantsOverlay {
            lastOverlay = now
            if let image = makeOverlay(pixels: pixels,
                                       width: width,
                                       height: height,
                                       stride: stride,
                                       mode: mode), let callback = onOverlay {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { callback(image) }
                }
            }
        }
    }

    /// A 96x72 RGBA overlay. It is scaled up by the view, so it costs almost nothing.
    private func makeOverlay(pixels: UnsafePointer<UInt8>,
                             width: Int,
                             height: Int,
                             stride: Int,
                             mode: CinemaOverlay) -> CGImage? {
        let outWidth = 96
        let outHeight = 72
        var bytes = [UInt8](repeating: 0, count: outWidth * outHeight * 4)

        // Luminance of one cell of the 96x72 grid, mapped back to the preview.
        func cellLuma(_ cx: Int, _ cy: Int) -> Float {
            let sx = min(width - 1, max(0, cx) * width / outWidth)
            let sy = min(height - 1, max(0, cy) * height / outHeight)
            return lumaAt(pixels, stride, sx, sy)
        }

        for outY in 0..<outHeight {
            let sourceY = min(height - 1, outY * height / outHeight)
            let row = pixels + sourceY * stride
            for outX in 0..<outWidth {
                let sourceX = min(width - 1, outX * width / outWidth)
                let offset = sourceX * 4
                let b = Float(row[offset]) / 255
                let g = Float(row[offset + 1]) / 255
                let r = Float(row[offset + 2]) / 255
                let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b

                var colour = (r: UInt8(0), g: UInt8(0), b: UInt8(0), a: UInt8(0))
                switch mode {
                case .off:
                    break
                case .peaking:
                    // Compare neighbouring cells of the overlay grid, so the
                    // test runs at the scale the outline is drawn at.
                    let gradient = abs(cellLuma(outX + 1, outY) - cellLuma(outX - 1, outY))
                        + abs(cellLuma(outX, outY + 1) - cellLuma(outX, outY - 1))
                    if gradient > 0.16 {
                        colour = (255, 40, 40, 235)
                    }
                case .zebras:
                    if luma > 0.94, (outX + outY) % 4 < 2 {
                        colour = (255, 0, 200, 220)
                    }
                case .falseColour:
                    let mapped = falseColour(luma)
                    colour = (mapped.0, mapped.1, mapped.2, 210)
                }
                let index = (outY * outWidth + outX) * 4
                bytes[index] = colour.r
                bytes[index + 1] = colour.g
                bytes[index + 2] = colour.b
                bytes[index + 3] = colour.a
            }
        }

        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: outWidth,
                                  height: outHeight,
                                  bitsPerComponent: 8,
                                  bitsPerPixel: 32,
                                  bytesPerRow: outWidth * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider,
                                  decode: nil,
                                  shouldInterpolate: true,
                                  intent: .defaultIntent) else { return nil }
        return image
    }

    private func lumaAt(_ pixels: UnsafePointer<UInt8>, _ stride: Int, _ x: Int, _ y: Int) -> Float {
        let row = pixels + y * stride
        let offset = x * 4
        let b = Float(row[offset]) / 255
        let g = Float(row[offset + 1]) / 255
        let r = Float(row[offset + 2]) / 255
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    private func falseColour(_ luma: Float) -> (UInt8, UInt8, UInt8) {
        let stops: [(Float, (Float, Float, Float))] = [
            (0.00, (0.0, 0.0, 0.5)),
            (0.15, (0.0, 0.4, 1.0)),
            (0.35, (0.0, 0.9, 0.9)),
            (0.50, (0.2, 1.0, 0.2)),
            (0.70, (1.0, 0.9, 0.0)),
            (0.85, (1.0, 0.4, 0.0)),
            (1.00, (1.0, 0.0, 0.0))
        ]
        var lower = stops[0]
        var upper = stops[stops.count - 1]
        for index in 0..<(stops.count - 1) where luma >= stops[index].0 && luma <= stops[index + 1].0 {
            lower = stops[index]
            upper = stops[index + 1]
            break
        }
        let span = max(upper.0 - lower.0, 1e-4)
        let t = min(max((luma - lower.0) / span, 0), 1)
        let low = lower.1
        let high = upper.1
        let r = low.0 + (high.0 - low.0) * t
        let g = low.1 + (high.1 - low.1) * t
        let b = low.2 + (high.2 - low.2) * t
        return (UInt8(r * 255), UInt8(g * 255), UInt8(b * 255))
    }
}
