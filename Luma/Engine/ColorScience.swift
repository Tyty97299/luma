import Foundation

/// Colour maths that must be identical in the DNG path, the camera and the
/// tests. It is pure Foundation, so `swift test` can check it without a phone.
enum ColorScience {
    // MARK: - White balance

    /// Gains for a target light temperature, normalised on green.
    /// Tanner Helland's approximation of the black-body curve.
    static func whiteBalanceGains(kelvin: Double) -> (red: Double, green: Double, blue: Double) {
        let temperature = max(1500, min(kelvin, 12000)) / 100
        let red: Double
        let green: Double
        let blue: Double
        if temperature <= 66 {
            red = 255
            green = 99.4708025861 * log(temperature) - 161.1195681661
            blue = temperature <= 19 ? 0 : 138.5177312231 * log(temperature - 10) - 305.0447927307
        } else {
            red = 329.698727446 * pow(temperature - 60, -0.1332047592)
            green = 288.1221695283 * pow(temperature - 60, -0.0755148492)
            blue = 255
        }
        let safeRed = max(red, 1)
        let safeGreen = max(green, 1)
        let safeBlue = max(blue, 1)
        return (safeGreen / safeRed, 1, safeGreen / safeBlue)
    }

    /// Gains clamped to what the capture device reports it can apply.
    static func whiteBalanceGains(kelvin: Double, maxGain: Double) -> (red: Double, green: Double, blue: Double) {
        let gains = whiteBalanceGains(kelvin: max(1500, min(kelvin, 9000)))
        let limit = max(maxGain, 1)
        return (min(max(gains.red, 1), limit), 1, min(max(gains.blue, 1), limit))
    }

    // MARK: - Camera native RGB to Display P3

    /// XYZ (D65) to linear Display P3.
    static let xyzToP3: [[Double]] = [
        [2.493496911941425, -0.9313836179191239, -0.40271078445071684],
        [-0.8294889695615747, 1.7626640603183463, 0.023624685841943577],
        [0.03584583024378447, -0.07617238926804182, 0.9568845240076872]
    ]

    /// Bradford adaptation from D50 to D65.
    static let d50ToD65: [[Double]] = [
        [0.9555766, -0.0230393, 0.0631636],
        [-0.0282895, 1.0099416, 0.0210077],
        [0.0122982, -0.0204830, 1.3299098]
    ]

    static let identity: [[Double]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]

    /// ColorMatrix1 maps camera RGB to XYZ under illuminant 1. Fold it with the
    /// adaptation and the P3 matrix so the demosaic can apply one 3x3.
    /// Returns nil when the matrix is unusable, so the caller can say so.
    static func cameraToP3(colorMatrix1 values: [Double], illuminant: Int) -> [Float]? {
        guard values.count >= 9 else { return nil }
        let cameraToXYZ = [[values[0], values[1], values[2]],
                           [values[3], values[4], values[5]],
                           [values[6], values[7], values[8]]]
        let adaptation = illuminant == 23 ? d50ToD65 : identity
        let combined = multiply(xyzToP3, multiply(adaptation, cameraToXYZ))
        let flat = combined.flatMap { $0 }
        guard flat.count == 9, flat.allSatisfy({ $0.isFinite }) else { return nil }
        // A matrix that maps neutral to near black would ruin the photo.
        let rowSums = combined.map { $0.reduce(0, +) }
        guard rowSums.allSatisfy({ abs($0) > 0.05 }) else { return nil }
        return flat.map { Float($0) }
    }

    /// Apply a row-major 3x3 to an RGB triple. Used by the tests and by any
    /// CPU path that must agree with the demosaic.
    static func apply(_ matrix: [Float], to rgb: (Double, Double, Double)) -> (Double, Double, Double) {
        guard matrix.count >= 9 else { return rgb }
        let r = Double(matrix[0]) * rgb.0 + Double(matrix[1]) * rgb.1 + Double(matrix[2]) * rgb.2
        let g = Double(matrix[3]) * rgb.0 + Double(matrix[4]) * rgb.1 + Double(matrix[5]) * rgb.2
        let b = Double(matrix[6]) * rgb.0 + Double(matrix[7]) * rgb.1 + Double(matrix[8]) * rgb.2
        return (r, g, b)
    }

    static func multiply(_ a: [[Double]], _ b: [[Double]]) -> [[Double]] {
        var result = [[Double]](repeating: [0, 0, 0], count: 3)
        for row in 0..<3 {
            for column in 0..<3 {
                result[row][column] = a[row][0] * b[0][column]
                    + a[row][1] * b[1][column]
                    + a[row][2] * b[2][column]
            }
        }
        return result
    }

    // MARK: - Tone curve

    /// The filmic shoulder, then the display encode. This is the same curve the
    /// tone-map kernel runs, in the same order, so the CPU fallback and the GPU
    /// path agree. Input is linear scene light, output is display encoded.
    static func filmic(_ linear: Double) -> Double {
        let x = max(linear, 0) * 0.9
        let mapped = (x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14)
        let clamped = min(max(mapped, 0), 1)
        return pow(clamped, 1.0 / 2.2)
    }

    /// The five control points `CIToneCurve` needs to copy `filmic`.
    static func toneCurvePoints() -> [(x: Double, y: Double)] {
        [0.0, 0.25, 0.5, 0.75, 1.0].map { x in
            (x, filmic(x))
        }
    }
}
