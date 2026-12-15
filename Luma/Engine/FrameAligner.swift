import Foundation
#if canImport(CoreImage)
import CoreImage
#endif

/// Finds how far a frame moved and turned, so a bracket can be merged without
/// doubled edges.
///
/// The estimate runs on a downscaled luminance plane: a coarse normalised
/// translation search, an angle scan, then a multi-scale Gauss-Newton fit for
/// translation and rotation together. Exposure changes are removed by
/// normalising each plane; rotation is around the centre of the frame.
///
/// Conventions: plane rows run top-down. `dx` is how far the target content
/// moved right (plane pixels), `dy` how far it moved down, and
/// `rotationDegrees` how far it turned clockwise on screen. The warp used to
/// undo the motion samples the target at
/// `u = cx + dx + cos(a)(x-cx) - sin(a)(y-cy)`,
/// `v = cy + dy + sin(a)(x-cx) + cos(a)(y-cy)`.
struct FrameAligner {
    struct Shift {
        var dx: Double
        var dy: Double
        var confidence: Double
    }

    struct Transform {
        var dx: Double
        var dy: Double
        var rotationDegrees: Double
        var confidence: Double
    }

    struct Plane {
        var values: [Float]
        var width: Int
        var height: Int
    }

    /// Longest side of the luma plane the estimator sees. At 12 MP (4032 wide)
    /// one plane pixel is 7.9 full pixels; at 48 MP (8000 wide) it is 15.6.
    static let planeSize = 512

    // MARK: - Luma plane

    #if canImport(CoreImage)
    static func lumaPlane(from image: CIImage, context: CIContext, size: Int = planeSize) -> Plane? {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let scale = CGFloat(size) / max(extent.width, extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let width = max(8, Int(scaled.extent.width.rounded(.down)))
        let height = max(8, Int(scaled.extent.height.rounded(.down)))
        // RGBA8 is supported by every CoreImage renderer; L8 rendering was
        // not reliable on macOS 26 and trapped during the picture check.
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let moved = scaled.transformed(by: CGAffineTransform(translationX: -scaled.extent.origin.x,
                                                             y: -scaled.extent.origin.y))
        context.render(moved,
                       toBitmap: &bytes,
                       rowBytes: width * 4,
                       bounds: bounds,
                       format: .RGBA8,
                       colorSpace: CGColorSpaceCreateDeviceRGB())
        var values = [Float](repeating: 0, count: width * height)
        for index in 0..<(width * height) {
            let offset = index * 4
            let r = Float(bytes[offset]) / 255
            let g = Float(bytes[offset + 1]) / 255
            let b = Float(bytes[offset + 2]) / 255
            values[index] = 0.2126 * r + 0.7152 * g + 0.0722 * b
        }
        return Plane(values: values, width: width, height: height)
    }

    /// Moves the target image back onto the reference frame.
    ///
    /// Plane rows run top-down while CoreImage coordinates run bottom-up, so a
    /// target that moved down (+dy in the plane) is moved up (+dy in CoreImage).
    static func aligned(_ image: CIImage,
                        transform: Transform,
                        referenceExtent: CGRect,
                        planeWidth: Int,
                        planeHeight: Int) -> CIImage {
        let width = max(planeWidth, 1)
        let height = max(planeHeight, 1)
        let sx = referenceExtent.width / CGFloat(width)
        let sy = referenceExtent.height / CGFloat(height)
        let centreX = referenceExtent.minX + CGFloat(width) * 0.5 * sx
        let centreY = referenceExtent.maxY - CGFloat(height) * 0.5 * sy
        let shiftX = CGFloat(transform.dx) * sx
        let shiftY = -CGFloat(transform.dy) * sy
        let angle = CGFloat(transform.rotationDegrees * .pi / 180)
        let cosine = cos(angle)
        let sine = sin(angle)
        // p' = R(+angle)(p - centre - shift) + centre, with R a standard
        // counter-clockwise rotation in CoreImage's bottom-up coordinates.
        let movedX = centreX + shiftX
        let movedY = centreY + shiftY
        let tx = centreX - (cosine * movedX - sine * movedY)
        let ty = centreY - (sine * movedX + cosine * movedY)
        let affine = CGAffineTransform(a: cosine, b: sine, c: -sine, d: cosine, tx: tx, ty: ty)
        return image.transformed(by: affine)
    }
    #endif

    // MARK: - Estimation

    static func estimateShift(reference: Plane, target: Plane, searchRadius: Int = 12) -> Shift {
        let result = estimateTransform(reference: reference, target: target, searchRadius: searchRadius)
        return Shift(dx: result.dx, dy: result.dy, confidence: result.confidence)
    }

    /// Estimates the motion of `target` relative to `reference`.
    /// `searchRadius` is in full plane pixels.
    static func estimateTransform(reference: Plane, target: Plane, searchRadius: Int = 12) -> Transform {
        guard reference.width == target.width, reference.height == target.height,
              reference.width >= 32, reference.height >= 32,
              reference.values.count == reference.width * reference.height,
              target.values.count == target.width * target.height else {
            return Transform(dx: 0, dy: 0, rotationDegrees: 0, confidence: 0)
        }
        // Pyramid: quarter, half, full. Each level is normalised on its own so
        // an exposure change becomes a scale that drops out.
        let fullR = normalised(reference)
        let fullT = normalised(target)
        let halfR = downsample(fullR, width: reference.width, height: reference.height)
        let halfT = downsample(fullT, width: reference.width, height: reference.height)
        let quarterR = downsample(halfR, width: halfR.width, height: halfR.height)
        let quarterT = downsample(halfT, width: halfT.width, height: halfT.height)
        let fullSoftR = softened(fullR)
        let fullSoftT = softened(fullT)
        let levels: [(r: Level, t: Level)] = [(quarterR, quarterT), (halfR, halfT), (fullSoftR, fullSoftT)]

        let qW = quarterR.width
        let qH = quarterR.height
        let qRadius = max(1, min((qW - 16) / 4, Int((Double(searchRadius) / 4).rounded(.up)) + 1))
        // 1) Coarse translation on the quarter plane with normalised values.
        var best = (dx: 0, dy: 0, score: -Float.greatestFiniteMagnitude)
        let qMargin = min(6, min(qW, qH) / 8)
        for dy in -qRadius...qRadius {
            for dx in -qRadius...qRadius {
                var sum: Float = 0
                var count: Float = 0
                var y = qMargin
                while y < qH - qMargin {
                    let ty = y + dy
                    if ty >= 0, ty < qH {
                        let rowR = y * qW
                        let rowT = ty * qW
                        var x = qMargin
                        while x < qW - qMargin {
                            let tx = x + dx
                            if tx >= 0, tx < qW {
                                sum += quarterR.values[rowR + x] * quarterT.values[rowT + tx]
                                count += 1
                            }
                            x += 1
                        }
                    }
                    y += 1
                }
                let score = count > 0 ? sum / count : -Float.greatestFiniteMagnitude
                if score > best.score {
                    best = (dx, dy, score)
                }
            }
        }

        // 2) Angle scan at the quarter plane: rotation is around the centre, so
        // the coarse centre shift still lines the middles up.
        var angle = 0.0
        var bestAngleScore = -Float.greatestFiniteMagnitude
        var candidate = -2.0
        while candidate <= 2.0001 {
            let score = correlation(reference: quarterR,
                                    target: quarterT,
                                    dx: Double(best.dx), dy: Double(best.dy),
                                    angleDegrees: candidate,
                                    margin: qMargin)
            if score > bestAngleScore {
                bestAngleScore = score
                angle = candidate
            }
            candidate += 0.25
        }

        // 3) Multi-scale Gauss-Newton for dx, dy and angle together.
        var dx = Double(best.dx)
        var dy = Double(best.dy)
        let steps: [(iterations: Int, stride: Int)] = [(8, 1), (8, 1), (6, 1)]
        for (index, level) in levels.enumerated() {
            if index > 0 {
                dx *= 2
                dy *= 2
            }
            refine(reference: level.r, target: level.t, dx: &dx, dy: &dy, angleDegrees: &angle,
                   iterations: steps[index].iterations, stride: steps[index].stride)
        }

        // 4) Confidence is the normalised correlation after alignment.
        let final = correlation(reference: fullR, target: fullT, dx: dx, dy: dy,
                                angleDegrees: angle, margin: min(12, min(reference.width, reference.height) / 8))
        let confidence = max(0, min(1, Double(final)))
        return Transform(dx: dx, dy: dy, rotationDegrees: angle, confidence: confidence)
    }

    // MARK: - Pyramid helpers

    private struct Level {
        var values: [Float]
        var width: Int
        var height: Int
    }

    /// Zero mean, unit standard deviation; ignores non-finite values.
    private static func normalised(_ plane: Plane) -> Level {
        var clean = plane.values
        var total: Float = 0
        var count: Float = 0
        for index in clean.indices {
            let value = clean[index]
            if value.isFinite {
                total += value
                count += 1
            } else {
                clean[index] = 0
            }
        }
        let mean = count > 0 ? total / count : 0
        var variance: Float = 0
        for value in clean {
            let delta = value - mean
            variance += delta * delta
        }
        let deviation = sqrt(max(variance / max(count, 1), 1e-8))
        for index in clean.indices {
            clean[index] = (clean[index] - mean) / deviation
        }
        return Level(values: clean, width: plane.width, height: plane.height)
    }

    /// A 3x3 binomial low-pass, normalised again. Used only for the finest
    /// Gauss-Newton level: it keeps noise and interpolation ripple from pulling
    /// a very small subpixel offset away from the truth.
    private static func softened(_ level: Level) -> Level {
        let w = level.width
        let h = level.height
        var out = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let yUp = max(0, y - 1) * w
            let yMid = y * w
            let yDown = min(h - 1, y + 1) * w
            for x in 0..<w {
                let xPrev = max(0, x - 1)
                let xNext = min(w - 1, x + 1)
                let row = 2 * level.values[yMid + x]
                    + level.values[yMid + xPrev] + level.values[yMid + xNext]
                let up = 2 * level.values[yUp + x] + level.values[yUp + xPrev] + level.values[yUp + xNext]
                let down = 2 * level.values[yDown + x] + level.values[yDown + xPrev] + level.values[yDown + xNext]
                out[yMid + x] = (row * 2 + up + down) / 16
            }
        }
        return normalised(Plane(values: out, width: w, height: h))
    }

    private static func downsample(_ level: Level, width: Int, height: Int) -> Level {
        let outW = max(8, (width + 1) / 2)
        let outH = max(8, (height + 1) / 2)
        // Box average, then normalise again. The source level is already
        // normalised, but averaging changes the local contrast.
        var out = [Float](repeating: 0, count: outW * outH)
        for y in 0..<outH {
            let y0 = min(2 * y, height - 1)
            let y1 = min(2 * y + 1, height - 1)
            for x in 0..<outW {
                let x0 = min(2 * x, width - 1)
                let x1 = min(2 * x + 1, width - 1)
                out[y * outW + x] = 0.25 * (level.values[y0 * width + x0]
                                            + level.values[y0 * width + x1]
                                            + level.values[y1 * width + x0]
                                            + level.values[y1 * width + x1])
            }
        }
        let plane = Plane(values: out, width: outW, height: outH)
        return normalised(plane)
    }

    // MARK: - Sampling and correlation

    /// Bilinear sample of an already-normalised level. Returns nil outside.
    @inline(__always)
    private static func sample(_ level: Level, _ x: Float, _ y: Float) -> Float? {
        guard x >= 0, y >= 0, x <= Float(level.width - 1), y <= Float(level.height - 1) else { return nil }
        let x0 = Int(x)
        let y0 = Int(y)
        let x1 = min(x0 + 1, level.width - 1)
        let y1 = min(y0 + 1, level.height - 1)
        let fx = x - Float(x0)
        let fy = y - Float(y0)
        let a = level.values[y0 * level.width + x0]
        let b = level.values[y0 * level.width + x1]
        let c = level.values[y1 * level.width + x0]
        let d = level.values[y1 * level.width + x1]
        let top = a + (b - a) * fx
        let bottom = c + (d - c) * fx
        return top + (bottom - top) * fy
    }

    private static func correlation(reference: Level,
                                    target: Level,
                                    dx: Double,
                                    dy: Double,
                                    angleDegrees: Double,
                                    margin: Int) -> Float {
        let width = reference.width
        let height = reference.height
        let cx = Double(width) * 0.5
        let cy = Double(height) * 0.5
        let angle = angleDegrees * .pi / 180
        let cosine = cos(angle)
        let sine = sin(angle)
        let x0 = max(0, margin)
        let x1 = min(width, width - margin)
        let y0 = max(0, margin)
        let y1 = min(height, height - margin)
        guard x1 > x0, y1 > y0 else { return 0 }
        var total: Float = 0
        var count: Float = 0
        for y in y0..<y1 {
            let ry = Double(y) - cy
            for x in x0..<x1 {
                let rx = Double(x) - cx
                let u = Float(cx + dx + cosine * rx - sine * ry)
                let v = Float(cy + dy + sine * rx + cosine * ry)
                guard let warped = sample(target, u, v) else { continue }
                total += warped * reference.values[y * width + x]
                count += 1
            }
        }
        return count > 0 ? total / count : 0
    }

    /// Gauss-Newton fit of (dx, dy, angle) at one pyramid level.
    private static func refine(reference: Level,
                               target: Level,
                               dx: inout Double,
                               dy: inout Double,
                               angleDegrees: inout Double,
                               iterations: Int,
                               stride: Int) {
        let width = reference.width
        let height = reference.height
        let cx = Double(width) * 0.5
        let cy = Double(height) * 0.5
        let margin = min(10, min(width, height) / 10)
        let x0 = margin
        let x1 = width - margin
        let y0 = margin
        let y1 = height - margin
        guard x1 > x0, y1 > y0 else { return }
        let step = max(1, stride)

        for _ in 0..<iterations {
            let angle = angleDegrees * .pi / 180
            let cosine = cos(angle)
            let sine = sin(angle)
            var h = [Double](repeating: 0, count: 9)
            var g = [Double](repeating: 0, count: 3)
            var energy = 0.0
            var used = 0.0
            var y = y0
            while y < y1 {
                let ry = Double(y) - cy
                var x = x0
                while x < x1 {
                    let rx = Double(x) - cx
                    let u = Float(cx + dx + cosine * rx - sine * ry)
                    let v = Float(cy + dy + sine * rx + cosine * ry)
                    if let fit = sampleAndGradient(target, u, v) {
                        // Value and gradient of the target at the sampled point.
                        let tx = fit.gx
                        let ty = fit.gy
                        // u_theta = -sin*rx - cos*ry, v_theta = cos*rx - sin*ry
                        let du = -sine * rx - cosine * ry
                        let dv = cosine * rx - sine * ry
                        let j0 = Double(tx)
                        let j1 = Double(ty)
                        let j2 = Double(tx) * du + Double(ty) * dv
                        let residual = Double(fit.value) - Double(reference.values[y * width + x])
                        // Soft clamp very large residuals (clipping, a passing
                        // stranger) so they cannot pull the fit away.
                        let limit = 3.0
                        let weight = abs(residual) > limit ? limit / abs(residual) : 1.0
                        let w = weight
                        h[0] += w * j0 * j0
                        h[1] += w * j0 * j1
                        h[2] += w * j0 * j2
                        h[4] += w * j1 * j1
                        h[5] += w * j1 * j2
                        h[8] += w * j2 * j2
                        g[0] -= w * j0 * residual
                        g[1] -= w * j1 * residual
                        g[2] -= w * j2 * residual
                        energy += residual * residual
                        used += 1
                    }
                    x += step
                }
                y += step
            }
            h[3] = h[1]
            h[6] = h[2]
            h[7] = h[5]
            // Levenberg damping, scaled to the diagonal.
            let damping = 1e-6 * max(h[0] + h[4] + h[8], 1e-9)
            h[0] += damping
            h[4] += damping
            h[8] += damping
            guard let delta = solve3(h, g), used > 0 else { break }
            // A step larger than the linearisation can support is cut down.
            let shift = (delta[0] * delta[0] + delta[1] * delta[1]).squareRoot()
            let turn = abs(delta[2]) * 180 / .pi
            let scale = max(1.0, shift / 4.0, turn / 1.0)
            dx += delta[0] / scale
            dy += delta[1] / scale
            angleDegrees += delta[2] * 180 / .pi / scale
            if !dx.isFinite || !dy.isFinite || !angleDegrees.isFinite { break }
            if energy <= 0 || used <= 0 { break }
            if abs(delta[0]) < 1e-5, abs(delta[1]) < 1e-5, abs(delta[2]) < 1e-6 { break }
        }
    }

    /// Catmull-Rom bicubic value and gradient at a point. Cubic sampling keeps
    /// the subpixel fit from being pulled toward zero by bilinear smoothing.
    @inline(__always)
    private static func sampleAndGradient(_ level: Level, _ x: Float, _ y: Float) -> (value: Float, gx: Float, gy: Float)? {
        guard x >= 1, y >= 1, x < Float(level.width - 2), y < Float(level.height - 2) else { return nil }
        let x0 = Int(x)
        let y0 = Int(y)
        let fx = x - Float(x0)
        let fy = y - Float(y0)
        let fx2 = fx * fx
        let fx3 = fx2 * fx
        let wx0 = -0.5 * fx3 + fx2 - 0.5 * fx
        let wx1 = 1.5 * fx3 - 2.5 * fx2 + 1
        let wx2 = -1.5 * fx3 + 2 * fx2 + 0.5 * fx
        let wx3 = 0.5 * fx3 - 0.5 * fx2
        let dx0 = -1.5 * fx2 + 2 * fx - 0.5
        let dx1 = 4.5 * fx2 - 5 * fx
        let dx2 = -4.5 * fx2 + 4 * fx + 0.5
        let dx3 = 1.5 * fx2 - fx
        let fy2 = fy * fy
        let fy3 = fy2 * fy
        let wy0 = -0.5 * fy3 + fy2 - 0.5 * fy
        let wy1 = 1.5 * fy3 - 2.5 * fy2 + 1
        let wy2 = -1.5 * fy3 + 2 * fy2 + 0.5 * fy
        let wy3 = 0.5 * fy3 - 0.5 * fy2
        let dy0 = -1.5 * fy2 + 2 * fy - 0.5
        let dy1 = 4.5 * fy2 - 5 * fy
        let dy2 = -4.5 * fy2 + 4 * fy + 0.5
        let dy3 = 1.5 * fy2 - fy
        let w = level.width
        let base = (y0 - 1) * w + (x0 - 1)
        var hv = [Float](repeating: 0, count: 4)
        var hd = [Float](repeating: 0, count: 4)
        for row in 0..<4 {
            let offset = base + row * w
            let p0 = level.values[offset]
            let p1 = level.values[offset + 1]
            let p2 = level.values[offset + 2]
            let p3 = level.values[offset + 3]
            hv[row] = wx0 * p0 + wx1 * p1 + wx2 * p2 + wx3 * p3
            hd[row] = dx0 * p0 + dx1 * p1 + dx2 * p2 + dx3 * p3
        }
        let value = wy0 * hv[0] + wy1 * hv[1] + wy2 * hv[2] + wy3 * hv[3]
        let gy = dy0 * hv[0] + dy1 * hv[1] + dy2 * hv[2] + dy3 * hv[3]
        let gx = wy0 * hd[0] + wy1 * hd[1] + wy2 * hd[2] + wy3 * hd[3]
        return (value, gx, gy)
    }

    /// Solves a symmetric 3x3 system with Gaussian elimination.
    private static func solve3(_ matrix: [Double], _ rhs: [Double]) -> [Double]? {
        var a = [matrix[0], matrix[1], matrix[2],
                 matrix[3], matrix[4], matrix[5],
                 matrix[6], matrix[7], matrix[8]]
        var b = rhs
        for column in 0..<3 {
            var pivot = column
            for row in (column + 1)..<3 where abs(a[row * 3 + column]) > abs(a[pivot * 3 + column]) {
                pivot = row
            }
            guard abs(a[pivot * 3 + column]) > 1e-12 else { return nil }
            if pivot != column {
                for k in 0..<3 {
                    a.swapAt(column * 3 + k, pivot * 3 + k)
                }
                b.swapAt(column, pivot)
            }
            let divisor = a[column * 3 + column]
            for row in (column + 1)..<3 {
                let factor = a[row * 3 + column] / divisor
                guard factor != 0 else { continue }
                for k in column..<3 {
                    a[row * 3 + k] -= factor * a[column * 3 + k]
                }
                b[row] -= factor * b[column]
            }
        }
        var x = [Double](repeating: 0, count: 3)
        for row in (0..<3).reversed() {
            var sum = b[row]
            for k in (row + 1)..<3 {
                sum -= a[row * 3 + k] * x[k]
            }
            x[row] = sum / a[row * 3 + row]
            if !x[row].isFinite { return nil }
        }
        return x
    }
}
