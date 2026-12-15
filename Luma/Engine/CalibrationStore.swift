import Combine
import CoreImage
import Foundation

/// A dark-frame profile for one ISO: the bias map and the read noise.
struct DarkProfile: Codable, Identifiable {
    var id: String { "\(Int(iso))-\(Int(shutterSeconds * 1000))" }
    var iso: Float
    var shutterSeconds: Double
    var width: Int
    var height: Int
    var bias: [Float]
    var readNoise: Float
    var createdAt: Date
}

/// A flat-field profile for one lens: the gain map and the colour gains.
struct FlatProfile: Codable {
    var lensID: String
    var width: Int
    var height: Int
    var gain: [Float]
    var colorGain: [Float]
    var createdAt: Date
}

/// What the engine needs from calibration, copied so it can cross a thread.
struct CalibrationSnapshot {
    var bias: [Float]?
    var biasWidth: Int = 0
    var biasHeight: Int = 0
    var flat: [Float]?
    var flatWidth: Int = 0
    var flatHeight: Int = 0
    var colorGain: (Float, Float, Float) = (1, 1, 1)
    var readNoise: Float = 0
}

/// Stores the dark and flat frames the user shot on this phone.
///
/// Nothing is shipped as a fake profile. A profile exists only after the user
/// covers the lens or points it at a white wall and presses the button.
final class CalibrationStore: ObservableObject {
    @Published private(set) var darks: [DarkProfile] = []
    @Published private(set) var flats: [String: FlatProfile] = [:]
    @Published private(set) var lastMessage: String?

    private let root: URL
    private let darkURL: URL
    private let flatURL: URL
    private let fileManager = FileManager.default

    init() {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        root = support.appendingPathComponent("Luma/Calibration", isDirectory: true)
        darkURL = root.appendingPathComponent("dark.json")
        flatURL = root.appendingPathComponent("flat.json")
        try? fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        load()
    }

    private func load() {
        if let data = try? Data(contentsOf: darkURL),
           let decoded = try? JSONDecoder().decode([DarkProfile].self, from: data) {
            darks = decoded.sorted { $0.iso < $1.iso }
        }
        if let data = try? Data(contentsOf: flatURL),
           let decoded = try? JSONDecoder().decode([String: FlatProfile].self, from: data) {
            flats = decoded
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(darks) {
            try? data.write(to: darkURL, options: .atomic)
        }
        if let data = try? JSONEncoder().encode(flats) {
            try? data.write(to: flatURL, options: .atomic)
        }
    }

    func add(dark: DarkProfile) {
        darks.removeAll { abs($0.iso - dark.iso) < 1 && abs($0.shutterSeconds - dark.shutterSeconds) < 0.02 }
        darks.append(dark)
        darks.sort { $0.iso < $1.iso }
        save()
        lastMessage = "Dark profile saved for ISO \(Int(dark.iso))."
    }

    func add(flat: FlatProfile) {
        flats[flat.lensID] = flat
        save()
        lastMessage = "Flat field saved for this lens."
    }

    func removeAll() {
        darks = []
        flats = [:]
        save()
        lastMessage = "Calibration cleared."
    }

    /// The closest dark profile within a third of a stop.
    func dark(forISO iso: Float) -> DarkProfile? {
        guard iso > 0 else { return nil }
        return darks.min { abs(log2($0.iso / iso)) < abs(log2($1.iso / iso)) }
            .flatMap { abs(log2($0.iso / iso)) <= 0.34 ? $0 : nil }
    }

    func flat(forLens lensID: String) -> FlatProfile? {
        flats[lensID]
    }

    func snapshot(lensID: String, iso: Float) -> CalibrationSnapshot {
        var snapshot = CalibrationSnapshot()
        if let dark = dark(forISO: iso) {
            snapshot.bias = dark.bias
            snapshot.biasWidth = dark.width
            snapshot.biasHeight = dark.height
            snapshot.readNoise = dark.readNoise
        }
        if let flat = flat(forLens: lensID) {
            snapshot.flat = flat.gain
            snapshot.flatWidth = flat.width
            snapshot.flatHeight = flat.height
            if flat.colorGain.count >= 3 {
                snapshot.colorGain = (flat.colorGain[0], flat.colorGain[1], flat.colorGain[2])
            }
        }
        return snapshot
    }

    var summary: String {
        let darkText = darks.isEmpty ? "no dark frames" : "\(darks.count) dark profile\(darks.count == 1 ? "" : "s")"
        let flatText = flats.isEmpty ? "no flat frames" : "\(flats.count) flat field\(flats.count == 1 ? "" : "s")"
        return "\(darkText) · \(flatText)"
    }
}

/// Builds a profile from frames the camera just shot.
enum CalibrationBuilder {
    /// Average dark frames into a small bias map, and measure the read noise.
    static func darkProfile(urls: [URL], iso: Float, shutter: Double) -> DarkProfile? {
        var frames: [BayerFrame] = []
        for url in urls {
            if let frame = DNGReader.read(url: url) {
                frames.append(frame)
            }
        }
        guard frames.isEmpty == false else { return nil }
        let width = 32
        let height = 24
        var sum = [Double](repeating: 0, count: width * height)
        var squares = [Double](repeating: 0, count: width * height)

        for frame in frames {
            let map = downsample(frame, width: width, height: height)
            for index in 0..<(width * height) {
                sum[index] += map[index]
                squares[index] += map[index] * map[index]
            }
        }

        let count = Double(frames.count)
        let bias = sum.map { Float($0 / count) }
        var noise: Double = 0
        for index in 0..<(width * height) {
            let mean = sum[index] / count
            let variance = max(0, squares[index] / count - mean * mean)
            noise += sqrt(variance)
        }
        noise /= Double(width * height)

        return DarkProfile(iso: iso,
                           shutterSeconds: shutter,
                           width: width,
                           height: height,
                           bias: bias,
                           readNoise: Float(noise),
                           createdAt: Date())
    }

    /// Normalise a flat frame into a gain map, and measure the colour shading.
    static func flatProfile(url: URL, lensID: String, context: CIContext) -> FlatProfile? {
        guard let developed = RawDeveloper.develop(url: url, options: .init()) else { return nil }
        let width = 64
        let height = 48
        var pixels = [Float](repeating: 0, count: width * height * 4)
        let extent = developed.image.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let scaleX = CGFloat(width) / extent.width
        let scaleY = CGFloat(height) / extent.height
        let scaled = developed.image
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
            .transformed(by: CGAffineTransform(translationX: -extent.origin.x * scaleX,
                                               y: -extent.origin.y * scaleY))
        let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) ?? CGColorSpaceCreateDeviceRGB()
        context.render(scaled,
                       toBitmap: &pixels,
                       rowBytes: width * 16,
                       bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       format: .RGBAf,
                       colorSpace: space)

        var luma = [Float](repeating: 0, count: width * height)
        for index in 0..<(width * height) {
            let r = pixels[index * 4]
            let g = pixels[index * 4 + 1]
            let b = pixels[index * 4 + 2]
            luma[index] = max(0.2126 * r + 0.7152 * g + 0.0722 * b, 1e-5)
        }
        let sorted = luma.sorted()
        let reference = max(sorted[Int(Double(sorted.count - 1) * 0.9)], 1e-5)
        var gain = luma.map { min(max(reference / $0, 0.25), 4.0) }

        // Smooth the gain map so it corrects shading, not sensor dust.
        gain = boxBlur(gain, width: width, height: height, radius: 2)

        // Colour shading: compare the centre with the corners, per channel.
        var centre = [Double](repeating: 0, count: 3)
        var corner = [Double](repeating: 0, count: 3)
        var centreCount = 0.0
        var cornerCount = 0.0
        for y in 0..<height {
            for x in 0..<width {
                let index = (y * width + x) * 4
                let inCentre = x > width / 4 && x < width * 3 / 4 && y > height / 4 && y < height * 3 / 4
                let inCorner = (x < width / 6 || x > width * 5 / 6) && (y < height / 6 || y > height * 5 / 6)
                for channel in 0..<3 {
                    let value = Double(pixels[index + channel])
                    if inCentre {
                        centre[channel] += value
                    } else if inCorner {
                        corner[channel] += value
                    }
                }
                if inCentre { centreCount += 1 }
                if inCorner { cornerCount += 1 }
            }
        }
        var colorGain: [Float] = [1, 1, 1]
        if centreCount > 0, cornerCount > 0 {
            var ratios = [Double](repeating: 1, count: 3)
            for channel in 0..<3 {
                let centreMean = centre[channel] / centreCount
                let cornerMean = corner[channel] / cornerCount
                ratios[channel] = cornerMean > 1e-5 ? centreMean / cornerMean : 1
            }
            let green = max(ratios[1], 1e-5)
            colorGain = ratios.map { Float(min(max($0 / green, 0.5), 2.0)) }
        }

        return FlatProfile(lensID: lensID,
                           width: width,
                           height: height,
                           gain: gain,
                           colorGain: colorGain,
                           createdAt: Date())
    }

    private static func downsample(_ frame: BayerFrame, width: Int, height: Int) -> [Double] {
        var map = [Double](repeating: 0, count: width * height)
        var counts = [Double](repeating: 0, count: width * height)
        for y in 0..<frame.height {
            let targetY = min(height - 1, y * height / max(frame.height, 1))
            for x in 0..<frame.width {
                let targetX = min(width - 1, x * width / max(frame.width, 1))
                let index = targetY * width + targetX
                map[index] += Double(frame.pixels[y * frame.width + x])
                counts[index] += 1
            }
        }
        for index in 0..<(width * height) where counts[index] > 0 {
            map[index] /= counts[index]
        }
        return map
    }

    private static func boxBlur(_ values: [Float], width: Int, height: Int, radius: Int) -> [Float] {
        var output = values
        for y in 0..<height {
            for x in 0..<width {
                var sum: Float = 0
                var count: Float = 0
                for dy in -radius...radius {
                    for dx in -radius...radius {
                        let sx = min(max(x + dx, 0), width - 1)
                        let sy = min(max(y + dy, 0), height - 1)
                        sum += values[sy * width + sx]
                        count += 1
                    }
                }
                output[y * width + x] = sum / max(count, 1)
            }
        }
        return output
    }
}
