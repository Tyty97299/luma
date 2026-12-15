import Foundation

/// Colour maths that must be identical in the DNG path, the camera and the
/// tests. It is pure Foundation, so `swift test` can check it without a phone.
enum ColorScience {
    // MARK: - White balance

    /// The temperature where the white balance gains are exactly (1, 1, 1).
    static let referenceKelvin = 6500.0

    /// CIE 1931 2-degree colour matching functions every 10 nm, 380 to 780 nm:
    /// (x-bar, y-bar, z-bar). CIE 018:2019 Table 6, 10 nm subsample.
    private static let cie1931: [(x: Double, y: Double, z: Double)] = [
        (0.00137, 0.00004, 0.00645), (0.00424, 0.00012, 0.02005), (0.01431, 0.00040, 0.06785),
        (0.04351, 0.00121, 0.20740), (0.13438, 0.00400, 0.64560), (0.28390, 0.01160, 1.38560),
        (0.34828, 0.02300, 1.74706), (0.33620, 0.03800, 1.77211), (0.29080, 0.06000, 1.66920),
        (0.19536, 0.09098, 1.28764), (0.09564, 0.13902, 0.81295), (0.03201, 0.20802, 0.46518),
        (0.00490, 0.32300, 0.27200), (0.00930, 0.50300, 0.15820), (0.06327, 0.71000, 0.07825),
        (0.16550, 0.86200, 0.04216), (0.29040, 0.95400, 0.02030), (0.43345, 0.99495, 0.00875),
        (0.59450, 0.99500, 0.00390), (0.76210, 0.95200, 0.00210), (0.91630, 0.87000, 0.00165),
        (1.02630, 0.75700, 0.00110), (1.06220, 0.63100, 0.00080), (1.00260, 0.50300, 0.00034),
        (0.85445, 0.38100, 0.00019), (0.64240, 0.26500, 0.00005), (0.44790, 0.17500, 0.00002),
        (0.28350, 0.10700, 0.00000), (0.16490, 0.06100, 0.00000), (0.08740, 0.03200, 0.00000),
        (0.04677, 0.01700, 0.00000), (0.02270, 0.00821, 0.00000), (0.01136, 0.00410, 0.00000),
        (0.00579, 0.00209, 0.00000), (0.00290, 0.00105, 0.00000), (0.00144, 0.00052, 0.00000),
        (0.00069, 0.00025, 0.00000), (0.00033, 0.00012, 0.00000), (0.00017, 0.00006, 0.00000),
        (0.00008, 0.00003, 0.00000), (0.00004, 0.00001, 0.00000)
    ]

    /// The colour of a blackbody at `kelvin`, as linear Display P3 (the
    /// engine's working space), normalised on green.
    ///
    /// Planck's law integrated against the CIE 1931 2-degree observer every
    /// 10 nm, then XYZ to linear Display P3. This replaces Tanner Helland's
    /// rough RGB table, which left a neutral card 158/255 off at 3000 K.
    static func blackbodyP3(_ kelvin: Double) -> (r: Double, g: Double, b: Double) {
        let temperature = max(kelvin, 1)
        let h = 6.62607015e-34
        let c = 299792458.0
        let kB = 1.380649e-23
        var X = 0.0, Y = 0.0, Z = 0.0
        for (index, cmf) in cie1931.enumerated() {
            let wavelength = (380.0 + 10.0 * Double(index)) * 1e-9
            let exponent = (h * c) / (wavelength * kB * temperature)
            guard exponent < 700 else { continue }
            let spectral = 1.0 / (pow(wavelength, 5) * (exp(exponent) - 1))
            X += spectral * cmf.x
            Y += spectral * cmf.y
            Z += spectral * cmf.z
        }
        let flat = xyzToP3.flatMap { $0 }.map { Float($0) }
        let rgb = apply(flat, to: (X, Y, Z))
        let green = max(rgb.1, 1e-9)
        return (max(rgb.0, 1e-9) / green, 1, max(rgb.2, 1e-9) / green)
    }

    /// Gains for a target light temperature, normalised on green and relative
    /// to the 6500 K blackbody, which is exactly (1, 1, 1).
    ///
    /// A neutral card lit by a blackbody at `kelvin`, recorded relative to
    /// 6500 K, becomes neutral after these gains. Clamped to 1500...12000 K.
    static func whiteBalanceGains(kelvin: Double) -> (red: Double, green: Double, blue: Double) {
        let reference = blackbodyP3(referenceKelvin)
        let light = blackbodyP3(max(1500, min(kelvin, 12000)))
        return (reference.r / light.r, 1, reference.b / light.b)
    }

    /// Gains clamped to what the capture device reports it can apply. The
    /// device needs every gain at or above 1, so all three are divided by the
    /// smallest one before the clamp.
    static func whiteBalanceGains(kelvin: Double, maxGain: Double) -> (red: Double, green: Double, blue: Double) {
        let gains = whiteBalanceGains(kelvin: max(1500, min(kelvin, 9000)))
        let smallest = max(min(gains.red, min(gains.green, gains.blue)), 1e-9)
        let limit = max(maxGain, 1)
        return (min(max(gains.red / smallest, 1), limit),
                min(max(gains.green / smallest, 1), limit),
                min(max(gains.blue / smallest, 1), limit))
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
