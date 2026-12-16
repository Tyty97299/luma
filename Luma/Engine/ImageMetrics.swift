import CoreGraphics
import Foundation
import ImageIO
import UIKit

/// Real measurements on the pixels, used by the Compare screen.
///
/// Nothing here is an opinion: the sharpness score is the variance of a Laplacian,
/// the noise figure is the standard deviation of the flattest patches, and the
/// dynamic range is the distance in stops between the 1st and 99th percentile of
/// luminance. Both images are resampled to the same long edge before measuring, so
/// a 48 MP frame does not win just by having more pixels.
struct ImageMetrics: Sendable {
    var longEdge: Int
    var sharpness: Double
    var noise: Double
    var dynamicRange: Double
    var shadowPercent: Double
    var highlightPercent: Double
}

enum MetricsCalculator {
    static func metrics(for url: URL, longEdge: Int) -> ImageMetrics? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        return metrics(for: image, longEdge: longEdge)
    }

    static func metrics(forImageData data: Data, longEdge: Int) -> ImageMetrics? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        return metrics(for: image, longEdge: longEdge)
    }

    static func metrics(for image: UIImage, longEdge: Int) -> ImageMetrics? {
        guard let cgImage = image.cgImage else { return nil }
        return metrics(for: cgImage, longEdge: longEdge)
    }

    static func metrics(for image: CGImage, longEdge: Int) -> ImageMetrics? {
        let scale = CGFloat(longEdge) / CGFloat(max(image.width, image.height))
        let width = max(8, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(8, Int((CGFloat(image.height) * scale).rounded()))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var luma = [Double](repeating: 0, count: width * height)
        for index in 0..<(width * height) {
            let offset = index * 4
            let r = Double(pixels[offset])
            let g = Double(pixels[offset + 1])
            let b = Double(pixels[offset + 2])
            luma[index] = 0.2126 * r + 0.7152 * g + 0.0722 * b
        }

        // Sharpness: variance of the 4-neighbour Laplacian, ignoring the border.
        var laplacianSum = 0.0
        var laplacianSquares = 0.0
        var count = 0.0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let index = y * width + x
                let value = 4 * luma[index]
                    - luma[index - 1] - luma[index + 1]
                    - luma[index - width] - luma[index + width]
                laplacianSum += value
                laplacianSquares += value * value
                count += 1
            }
        }
        let mean = count > 0 ? laplacianSum / count : 0
        let variance = count > 0 ? max(laplacianSquares / count - mean * mean, 0) : 0
        let sharpness = variance.squareRoot()

        // Noise: the 10th percentile of 16 x 16 block standard deviations.
        var blockDeviations: [Double] = []
        let block = 16
        var blockY = 0
        while blockY + block <= height {
            var blockX = 0
            while blockX + block <= width {
                var sum = 0.0
                var squares = 0.0
                for y in blockY..<(blockY + block) {
                    for x in blockX..<(blockX + block) {
                        let value = luma[y * width + x]
                        sum += value
                        squares += value * value
                    }
                }
                let total = Double(block * block)
                let blockMean = sum / total
                blockDeviations.append(max(squares / total - blockMean * blockMean, 0).squareRoot())
                blockX += block
            }
            blockY += block
        }
        blockDeviations.sort()
        let noise = blockDeviations.isEmpty ? 0 : blockDeviations[blockDeviations.count / 10]

        // Dynamic range: 1st to 99th percentile, in stops.
        let sorted = luma.sorted()
        let low = sorted[Int(Double(sorted.count - 1) * 0.01)]
        let high = sorted[Int(Double(sorted.count - 1) * 0.99)]
        let range = log2((high + 1) / (low + 1))
        let shadow = Double(sorted.filter { $0 < 16 }.count) / Double(sorted.count) * 100
        let highlight = Double(sorted.filter { $0 > 245 }.count) / Double(sorted.count) * 100

        return ImageMetrics(longEdge: max(width, height),
                            sharpness: sharpness,
                            noise: noise,
                            dynamicRange: max(0, range),
                            shadowPercent: shadow,
                            highlightPercent: highlight)
    }
}
