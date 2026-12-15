import XCTest
@testable import LumaMath

/// The DNG colour matrix. The input matrix here is the real P3-to-XYZ matrix,
/// so a D65 camera must come back as the identity and a D50 camera must adapt
/// its neutral to P3 white.
final class ColorMatrixTests: XCTestCase {
    /// Linear Display P3 to XYZ (D65).
    private let p3ToXYZ: [Double] = [
        0.4865709486482162, 0.26566769316909306, 0.1982172852343625,
        0.2289745640697488, 0.6917385218365064, 0.079286914093745,
        0.0000000000000000, 0.04511338185890264, 1.043944368900976
    ]

    func testD65RoundTripIsIdentity() {
        guard let matrix = ColorScience.cameraToP3(colorMatrix1: p3ToXYZ, illuminant: 21) else {
            return XCTFail("A valid matrix must not be rejected")
        }
        for index in 0..<9 {
            XCTAssertEqual(Double(matrix[index]), ColorScience.identity.flatMap { $0 }[index], accuracy: 0.002)
        }
        let white = ColorScience.apply(matrix, to: (1, 1, 1))
        XCTAssertEqual(white.0, 1.0, accuracy: 0.002)
        XCTAssertEqual(white.1, 1.0, accuracy: 0.002)
        XCTAssertEqual(white.2, 1.0, accuracy: 0.002)
    }

    /// A camera matrix referenced to D50: each row sums to the D50 white point.
    private func d50CameraMatrix() -> [Double] {
        let d50 = [0.96422, 1.0, 0.82521]
        let d65 = [0.95047, 1.0, 1.08883]
        var matrix = p3ToXYZ
        for row in 0..<3 {
            let factor = d50[row] / d65[row]
            for column in 0..<3 {
                matrix[row * 3 + column] *= factor
            }
        }
        return matrix
    }

    func testD50NeutralMapsToP3White() {
        guard let matrix = ColorScience.cameraToP3(colorMatrix1: d50CameraMatrix(), illuminant: 23) else {
            return XCTFail("A valid matrix must not be rejected")
        }
        // A D50 camera sends its neutral to D50 white; the Bradford adaptation
        // turns that into D65 white, which is 1,1,1 in linear Display P3.
        let white = ColorScience.apply(matrix, to: (1, 1, 1))
        XCTAssertEqual(white.0, 1.0, accuracy: 0.006)
        XCTAssertEqual(white.1, 1.0, accuracy: 0.006)
        XCTAssertEqual(white.2, 1.0, accuracy: 0.006)
    }

    func testTheD50PathIsNotTheD65Path() {
        guard let d65 = ColorScience.cameraToP3(colorMatrix1: p3ToXYZ, illuminant: 21),
              let d50 = ColorScience.cameraToP3(colorMatrix1: p3ToXYZ, illuminant: 23) else {
            return XCTFail("Both matrices must be accepted")
        }
        XCTAssertNotEqual(d65, d50)
    }

    func testZeroMatrixIsRejected() {
        XCTAssertNil(ColorScience.cameraToP3(colorMatrix1: [Double](repeating: 0, count: 9), illuminant: 21))
    }

    func testShortMatrixIsRejected() {
        XCTAssertNil(ColorScience.cameraToP3(colorMatrix1: [1, 0, 0, 0, 1, 0], illuminant: 21))
    }

    func testNonFiniteMatrixIsRejected() {
        var values = p3ToXYZ
        values[4] = .nan
        XCTAssertNil(ColorScience.cameraToP3(colorMatrix1: values, illuminant: 21))
    }

    func testApplyMapsTheNeutralAxis() {
        let identity = ColorScience.identity.flatMap { $0 }.map { Float($0) }
        let mapped = ColorScience.apply(identity, to: (0.25, 0.5, 0.75))
        XCTAssertEqual(mapped.0, 0.25, accuracy: 0.0001)
        XCTAssertEqual(mapped.1, 0.5, accuracy: 0.0001)
        XCTAssertEqual(mapped.2, 0.75, accuracy: 0.0001)
    }
}
