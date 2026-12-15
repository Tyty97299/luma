import AVFoundation
import Foundation

/// Builds the live luminance histogram from preview frames, away from the main thread.
final class HistogramAnalyzer: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    /// Called on the main thread, at most a few times a second.
    var onHistogram: (([Float], Float) -> Void)?

    private let bins = 64
    private var lastEmit = Date.distantPast

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = Date()
        guard now.timeIntervalSince(lastEmit) > 0.12 else { return }
        lastEmit = now
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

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

        let peak = histogram.max() ?? 1
        if peak > 0 {
            histogram = histogram.map { $0 / peak }
        }
        let mean = count > 0 ? total / Float(count) : 0
        DispatchQueue.main.async { [weak self] in
            self?.onHistogram?(histogram, mean)
        }
    }
}
