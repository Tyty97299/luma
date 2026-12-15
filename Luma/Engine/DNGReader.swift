import Foundation

/// A Bayer frame read straight from a DNG, with no system decoder.
struct BayerFrame {
    var width: Int
    var height: Int
    var pixels: [UInt16]
    /// 0 = RGGB, 1 = BGGR, 2 = GRBG, 3 = GBRG.
    var cfa: Int
    /// Black level per CFA colour, in the order R, G, B, G2.
    var black: [Float]
    var white: Float
    /// AsShotNeutral, normalised so green is 1.
    var neutral: (Float, Float, Float)
    var bitsPerSample: Int
    /// Camera native RGB to linear Display P3, row-major, from ColorMatrix1.
    /// Identity when the file has no matrix, and `hasColorMatrix` says so.
    var cameraToP3: [Float]
    var hasColorMatrix: Bool
}

/// A small TIFF/DNG reader for the uncompressed Bayer frame.
///
/// It supports what an iPhone writes for a Bayer DNG: one sample per pixel,
/// 8 or 16 bits, strips or tiles, no compression. Anything else returns nil and
/// the caller falls back to the system decoder, which the app then states.
enum DNGReader {
    private struct Entry {
        var type: Int
        var count: Int
        var valueField: Int
    }

    static func read(url: URL) -> BayerFrame? {
        guard let data = try? Data(contentsOf: url), data.count > 32 else { return nil }
        let little: Bool
        if data[0] == 0x49, data[1] == 0x49 {
            little = true
        } else if data[0] == 0x4D, data[1] == 0x4D {
            little = false
        } else {
            return nil
        }
        guard u16(data, 2, little) == 42 else { return nil }
        let firstIFD = Int(u32(data, 4, little))
        guard firstIFD > 8, firstIFD < data.count else { return nil }

        var candidates: [[UInt16: Entry]] = []
        var queue = [firstIFD]
        var seen = Set<Int>()
        while let offset = queue.popLast(), seen.contains(offset) == false, candidates.count < 8 {
            seen.insert(offset)
            guard let entries = readIFD(data, offset: offset, little: little) else { continue }
            candidates.append(entries)
            if let sub = entries[330] {
                for value in values(data, entry: sub, little: little) {
                    let next = Int(value)
                    if next > 8, next < data.count { queue.append(next) }
                }
            }
        }

        guard let raw = candidates.first(where: { $0[33421] != nil || $0[262].map { Int(values(data, entry: $0, little: little).first ?? 0) } == 32803 }) else {
            return nil
        }

        let width = Int(values(data, entry: raw[256], little: little).first ?? 0)
        let height = Int(values(data, entry: raw[257], little: little).first ?? 0)
        guard width > 0, height > 0, width * height < 200_000_000 else { return nil }

        let bits = Int(values(data, entry: raw[258], little: little).first ?? 16)
        let compression = Int(values(data, entry: raw[259], little: little).first ?? 1)
        let samples = Int(values(data, entry: raw[277], little: little).first ?? 1)
        guard compression == 1, samples == 1, bits == 8 || bits == 16 else { return nil }

        var pixels = [UInt16](repeating: 0, count: width * height)
        let bytesPerSample = bits / 8
        let rowBytes = width * bytesPerSample

        if let tileOffsets = raw[324], let tileCounts = raw[325] {
            let tileWidth = Int(values(data, entry: raw[322], little: little).first ?? 0)
            let tileLength = Int(values(data, entry: raw[323], little: little).first ?? 0)
            guard tileWidth > 0, tileLength > 0 else { return nil }
            let offsets = values(data, entry: tileOffsets, little: little).map { Int($0) }
            let counts = values(data, entry: tileCounts, little: little).map { Int($0) }
            guard offsets.count == counts.count, offsets.isEmpty == false else { return nil }
            let across = (width + tileWidth - 1) / tileWidth
            for (index, offset) in offsets.enumerated() {
                let count = counts[index]
                guard offset >= 0, count > 0, offset + count <= data.count else { continue }
                let tileX = (index % across) * tileWidth
                let tileY = (index / across) * tileLength
                for row in 0..<tileLength {
                    let y = tileY + row
                    guard y < height else { break }
                    let sourceRow = offset + row * tileWidth * bytesPerSample
                    guard sourceRow + tileWidth * bytesPerSample <= data.count else { break }
                    for column in 0..<tileWidth {
                        let x = tileX + column
                        guard x < width else { break }
                        let source = sourceRow + column * bytesPerSample
                        pixels[y * width + x] = sample(data, at: source, bits: bits, little: little)
                    }
                }
            }
        } else if let stripOffsets = raw[273], let stripCounts = raw[279] {
            let rowsPerStrip = Int(values(data, entry: raw[278], little: little).first ?? Double(height))
            let offsets = values(data, entry: stripOffsets, little: little).map { Int($0) }
            let counts = values(data, entry: stripCounts, little: little).map { Int($0) }
            guard offsets.count == counts.count, offsets.isEmpty == false else { return nil }
            for (index, offset) in offsets.enumerated() {
                let count = counts[index]
                guard offset >= 0, count > 0, offset + count <= data.count else { continue }
                let startRow = index * max(1, rowsPerStrip)
                let rows = min(max(1, rowsPerStrip), height - startRow)
                guard rows > 0 else { continue }
                for row in 0..<rows {
                    let sourceRow = offset + row * rowBytes
                    guard sourceRow + rowBytes <= data.count else { break }
                    let y = startRow + row
                    guard y < height else { break }
                    for column in 0..<width {
                        let source = sourceRow + column * bytesPerSample
                        pixels[y * width + column] = sample(data, at: source, bits: bits, little: little)
                    }
                }
            }
        } else {
            return nil
        }

        let pattern = values(data, entry: raw[33422], little: little).map { Int($0) }
        let cfa = cfaCode(pattern)

        var black = [Float](repeating: 0, count: 4)
        if let entry = raw[50714] {
            let levels = values(data, entry: entry, little: little).map { Float($0) }
            if levels.count >= 4 {
                black = Array(levels.prefix(4))
            } else if let first = levels.first {
                black = [first, first, first, first]
            }
        }
        let white = Float(values(data, entry: raw[50717], little: little).first ?? Double((1 << min(bits, 16)) - 1))

        var neutral: (Float, Float, Float) = (1, 1, 1)
        if let entry = raw[50728] {
            let values = values(data, entry: entry, little: little).map { Float($0) }
            if values.count >= 3, values[0] > 0, values[1] > 0, values[2] > 0 {
                let green = values[1]
                neutral = (green / values[0], 1, green / values[2])
            }
        }

        // The colour matrix is what makes the own demosaic correct. Without it
        // camera native RGB is not P3, and tagging it as P3 would be a lie.
        var cameraToP3: [Float] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
        var hasColorMatrix = false
        if let entry = raw[50721] {
            let matrix = values(data, entry: entry, little: little)
            let illuminant = Int(values(data, entry: raw[50778], little: little).first ?? 21)
            if matrix.count >= 9, let converted = colorMatrixToP3(matrix, illuminant: illuminant) {
                cameraToP3 = converted
                hasColorMatrix = true
            }
        }

        // Crop to the active area, then to the default crop.
        var cropX = 0
        var cropY = 0
        var cropWidth = width
        var cropHeight = height
        if let entry = raw[50829] {
            let area = values(data, entry: entry, little: little).map { Int($0) }
            if area.count >= 4 {
                let top = area[0], left = area[1], bottom = area[2], right = area[3]
                if right > left, bottom > top, right <= width, bottom <= height {
                    cropX = left
                    cropY = top
                    cropWidth = right - left
                    cropHeight = bottom - top
                }
            }
        }
        if let originEntry = raw[50719], let sizeEntry = raw[50720] {
            let origin = values(data, entry: originEntry, little: little).map { Int($0) }
            let size = values(data, entry: sizeEntry, little: little).map { Int($0) }
            if origin.count >= 2, size.count >= 2, size[0] > 0, size[1] > 0 {
                let x = cropX + origin[0]
                let y = cropY + origin[1]
                if x >= 0, y >= 0, x + size[0] <= width, y + size[1] <= height {
                    cropX = x
                    cropY = y
                    cropWidth = size[0]
                    cropHeight = size[1]
                }
            }
        }

        if cropX != 0 || cropY != 0 || cropWidth != width || cropHeight != height {
            var cropped = [UInt16](repeating: 0, count: cropWidth * cropHeight)
            for row in 0..<cropHeight {
                let source = (cropY + row) * width + cropX
                let destination = row * cropWidth
                cropped.replaceSubrange(destination..<(destination + cropWidth),
                                        with: pixels[source..<(source + cropWidth)])
            }
            pixels = cropped
        }

        return BayerFrame(width: cropWidth,
                          height: cropHeight,
                          pixels: pixels,
                          cfa: rotate(cfa, dx: cropX, dy: cropY),
                          black: black,
                          white: max(white, 1),
                          neutral: neutral,
                          bitsPerSample: bits,
                          cameraToP3: cameraToP3,
                          hasColorMatrix: hasColorMatrix)
    }

    // MARK: - Colour

    /// XYZ (D65) to linear Display P3.
    private static let xyzToP3: [[Double]] = [
        [2.493496911941425, -0.9313836179191239, -0.40271078445071684],
        [-0.8294889695615747, 1.7626640603183463, 0.023624685841943577],
        [0.03584583024378447, -0.07617238926804182, 0.9568845240076872]
    ]

    /// Bradford adaptation from D50 to D65.
    private static let d50ToD65: [[Double]] = [
        [0.9555766, -0.0230393, 0.0631636],
        [-0.0282895, 1.0099416, 0.0210077],
        [0.0122982, -0.0204830, 1.3299098]
    ]

    /// ColorMatrix1 maps camera RGB to XYZ under illuminant 1. Fold it with the
    /// adaptation and the P3 matrix so the demosaic can apply one 3x3.
    private static func colorMatrixToP3(_ values: [Double], illuminant: Int) -> [Float]? {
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

    private static let identity: [[Double]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]

    private static func multiply(_ a: [[Double]], _ b: [[Double]]) -> [[Double]] {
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

    // MARK: - TIFF

    private static func readIFD(_ data: Data, offset: Int, little: Bool) -> [UInt16: Entry]? {
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        let count = Int(u16(data, offset, little))
        guard count > 0, count < 512, offset + 2 + count * 12 <= data.count else { return nil }
        var entries: [UInt16: Entry] = [:]
        for index in 0..<count {
            let base = offset + 2 + index * 12
            let tag = u16(data, base, little)
            let type = Int(u16(data, base + 2, little))
            let valueCount = Int(u32(data, base + 4, little))
            entries[tag] = Entry(type: type, count: valueCount, valueField: base + 8)
        }
        return entries
    }

    private static func values(_ data: Data, entry: Entry?, little: Bool) -> [Double] {
        guard let entry, entry.count > 0, entry.count < 1_000_000 else { return [] }
        let size = typeSize(entry.type)
        guard size > 0 else { return [] }
        let total = size * entry.count
        let base: Int
        if total <= 4 {
            base = entry.valueField
        } else {
            base = Int(u32(data, entry.valueField, little))
        }
        guard base >= 0, base + total <= data.count else { return [] }

        switch entry.type {
        case 1, 7:
            return (0..<entry.count).map { Double(data[base + $0]) }
        case 3:
            return (0..<entry.count).map { Double(u16(data, base + $0 * 2, little)) }
        case 4:
            return (0..<entry.count).map { Double(u32(data, base + $0 * 4, little)) }
        case 5:
            return (0..<entry.count).map { index in
                let numerator = u32(data, base + index * 8, little)
                let denominator = u32(data, base + index * 8 + 4, little)
                return denominator == 0 ? 0 : Double(numerator) / Double(denominator)
            }
        case 6:
            return (0..<entry.count).map { Double(Int8(bitPattern: data[base + $0])) }
        case 8:
            return (0..<entry.count).map { Double(Int16(bitPattern: u16(data, base + $0 * 2, little))) }
        case 9:
            return (0..<entry.count).map { Double(Int32(bitPattern: u32(data, base + $0 * 4, little))) }
        case 10:
            return (0..<entry.count).map { index in
                let numerator = Int32(bitPattern: u32(data, base + index * 8, little))
                let denominator = Int32(bitPattern: u32(data, base + index * 8 + 4, little))
                return denominator == 0 ? 0 : Double(numerator) / Double(denominator)
            }
        case 11:
            return (0..<entry.count).map { Float(bitPattern: u32(data, base + $0 * 4, little)).isFinite ? Double(Float(bitPattern: u32(data, base + $0 * 4, little))) : 0 }
        case 12:
            return (0..<entry.count).map { index in
                let low = UInt64(u32(data, base + index * 8, little))
                let high = UInt64(u32(data, base + index * 8 + 4, little))
                let bits = little ? (low | (high << 32)) : ((low << 32) | high)
                let value = Double(bitPattern: bits)
                return value.isFinite ? value : 0
            }
        default:
            return []
        }
    }

    private static func typeSize(_ type: Int) -> Int {
        switch type {
        case 1, 2, 6, 7: 1
        case 3, 8: 2
        case 4, 9, 11: 4
        case 5, 10, 12: 8
        default: 0
        }
    }

    private static func u16(_ data: Data, _ offset: Int, _ little: Bool) -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else { return 0 }
        let a = UInt16(data[offset])
        let b = UInt16(data[offset + 1])
        return little ? (a | (b << 8)) : ((a << 8) | b)
    }

    private static func u32(_ data: Data, _ offset: Int, _ little: Bool) -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        let a = UInt32(data[offset])
        let b = UInt32(data[offset + 1])
        let c = UInt32(data[offset + 2])
        let d = UInt32(data[offset + 3])
        return little ? (a | (b << 8) | (c << 16) | (d << 24)) : ((a << 24) | (b << 16) | (c << 8) | d)
    }

    private static func sample(_ data: Data, at offset: Int, bits: Int, little: Bool) -> UInt16 {
        guard offset >= 0, offset + bits / 8 <= data.count else { return 0 }
        if bits == 8 {
            return UInt16(data[offset]) * 257
        }
        return u16(data, offset, little)
    }

    // MARK: - CFA

    private static func cfaCode(_ pattern: [Int]) -> Int {
        guard pattern.count >= 4 else { return 0 }
        let flat = Array(pattern.prefix(4))
        if flat == [0, 1, 1, 2] { return 0 }
        if flat == [2, 1, 1, 0] { return 1 }
        if flat == [1, 0, 2, 1] { return 2 }
        if flat == [1, 2, 0, 1] { return 3 }
        return 0
    }

    private static func rotate(_ cfa: Int, dx: Int, dy: Int) -> Int {
        let patterns: [[[Int]]] = [
            [[0, 1], [1, 2]],
            [[2, 1], [1, 0]],
            [[1, 0], [2, 1]],
            [[1, 2], [0, 1]]
        ]
        guard cfa >= 0, cfa < patterns.count else { return 0 }
        let pattern = patterns[cfa]
        let top = pattern[dy % 2]
        let bottom = pattern[(dy + 1) % 2]
        let flat = [top[dx % 2], top[(dx + 1) % 2], bottom[dx % 2], bottom[(dx + 1) % 2]]
        if flat == [0, 1, 1, 2] { return 0 }
        if flat == [2, 1, 1, 0] { return 1 }
        if flat == [1, 0, 2, 1] { return 2 }
        return 3
    }
}
