import Foundation

/// How much noise the denoiser should expect at a given ISO.
///
/// The model is `sigma = intercept + slope * log2(iso / 100)`. It can be fitted
/// to real dark-frame measurements, and it is pure maths, so the fit is checked
/// by `Tests/LumaMathTests` without a phone.
enum NoiseModel {
    struct Fit: Equatable {
        var intercept: Double
        var slope: Double
    }

    /// Least squares on log2(ISO). Returns nil when the table cannot constrain
    /// a line: fewer than two points, a single ISO, or a non-finite value.
    static func fit(points: [(iso: Double, sigma: Double)]) -> Fit? {
        let usable = points.filter { $0.iso > 0 && $0.sigma >= 0 && $0.sigma.isFinite }
        guard usable.count >= 2 else { return nil }
        let xs = usable.map { log2($0.iso / 100) }
        guard let minX = xs.min(), let maxX = xs.max(), maxX - minX > 0.001 else { return nil }
        let count = Double(usable.count)
        let meanX = xs.reduce(0, +) / count
        let meanY = usable.map { $0.sigma }.reduce(0, +) / count
        var numerator = 0.0
        var denominator = 0.0
        for (x, point) in zip(xs, usable) {
            numerator += (x - meanX) * (point.sigma - meanY)
            denominator += (x - meanX) * (x - meanX)
        }
        guard denominator > 1e-9 else { return nil }
        let slope = numerator / denominator
        let intercept = meanY - slope * meanX
        guard slope.isFinite, intercept.isFinite else { return nil }
        return Fit(intercept: intercept, slope: slope)
    }

    static func sigma(iso: Double, fit: Fit) -> Double {
        max(0, fit.intercept + fit.slope * log2(max(iso, 1) / 100))
    }

    /// The range sigma the edge-aware filter uses. It grows with ISO, with the
    /// user's strength, and a little when a dark frame measured real noise.
    static func sigmaRange(iso: Float, strength: Double, readNoise: Float = 0) -> Float {
        let isoFactor = min(max((Double(iso) - 60) / 3200, 0), 1)
        let measured = min(max(Double(readNoise) / 64, 0), 1) * 0.012
        let clampedStrength = min(max(strength, 0), 1)
        return Float(0.028 + 0.055 * isoFactor + 0.02 * clampedStrength + measured)
    }
}
