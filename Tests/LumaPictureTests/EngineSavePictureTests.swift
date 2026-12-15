#if canImport(ImageIO) && canImport(CoreImage) && canImport(UniformTypeIdentifiers)
import XCTest
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import LumaMath

/// Round-trip through the real ImageIO HEIF encoder and decoder that the app
/// uses (`PhotoEncoder.writeHEIF`). No GPU is needed. Every promised value is
/// printed as survived or lost, and a core loss fails the test.
final class EngineSavePictureTests: XCTestCase {
    private let fixedDate = Date(timeIntervalSince1970: 1_780_000_000)

    private func makeImage(_ width: Int, _ height: Int) throws -> CGImage {
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw PhotoEncoderError.encodeFailed
        }
        context.setFillColor(CGColor(colorSpace: space, components: [0.30, 0.52, 0.70, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(colorSpace: space, components: [0.82, 0.20, 0.12, 1])!)
        context.fill(CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        guard let image = context.makeImage() else { throw PhotoEncoderError.encodeFailed }
        return image
    }

    private func meta(_ orientation: UInt32) -> PhotoNoteMetadata {
        PhotoNoteMetadata(iso: 800, exposureSeconds: 1.0 / 60.0, focalLengthMM: 6.86,
                          lensName: "iPhone 16 Pro back camera 6.765mm f/1.78", modeTitle: "Photo",
                          orientation: orientation, date: fixedDate)
    }

    private func dict(_ value: Any?) -> [String: Any] {
        if let d = value as? [String: Any] { return d }
        var out: [String: Any] = [:]
        if let d = value as? NSDictionary {
            for (key, item) in d {
                if let key = key as? String { out[key] = item }
            }
        }
        return out
    }

    private func num(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        if let a = value as? [Any] { return a.compactMap { ($0 as? NSNumber)?.doubleValue }.first }
        if let a = value as? NSArray { return a.compactMap { ($0 as? NSNumber)?.doubleValue }.first }
        return nil
    }

    private func str(_ value: Any?) -> String? {
        if let s = value as? String { return s.trimmingCharacters(in: CharacterSet(charactersIn: "\0")) }
        if let data = value as? Data {
            var bytes = [UInt8](data)
            for prefix in ["ASCII\0\0\0", "UNICODE\0", "JIS\0\0\0\0\0", "UTF8\0\0\0\0"] {
                let p = Array(prefix.utf8)
                if bytes.count >= p.count, Array(bytes.prefix(p.count)) == p {
                    bytes.removeFirst(p.count)
                    break
                }
            }
            while bytes.last == 0 { bytes.removeLast() }
            return String(bytes: bytes, encoding: .utf8)
        }
        return nil
    }

    /// macOS returns the constant name `kCGColorSpaceDisplayP3` for the
    /// Display P3 space while the file profile is called "Display P3".
    private func isDisplayP3(_ name: String) -> Bool {
        name == "Display P3" || name == "kCGColorSpaceDisplayP3"
    }

    private func colorSpaceName(_ image: CGImage?) -> String {
        guard let space = image?.colorSpace else { return "nil" }
        if let name = space.name { return name as String }
        return "unnamed (model \(space.model.rawValue))"
    }

    private struct ReadBack {
        var ok = false
        var props: [String: Any] = [:]
        var exif: [String: Any] = [:]
        var tiff: [String: Any] = [:]
        var image: CGImage?
    }

    private func writeAndRead(_ image: CGImage, _ metadata: PhotoNoteMetadata, _ url: URL) -> ReadBack {
        var result = ReadBack()
        do {
            try PhotoEncoder.writeHEIF(image, to: url, metadata: metadata)
            result.ok = true
        } catch {
            return result
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return result }
        result.props = dict(CGImageSourceCopyPropertiesAtIndex(source, 0, nil))
        result.exif = dict(result.props[kCGImagePropertyExifDictionary as String])
        result.tiff = dict(result.props[kCGImagePropertyTIFFDictionary as String])
        result.image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        return result
    }

    private func line(_ field: String, _ promised: String, _ actual: String, _ ok: Bool) -> String {
        "| \(field) | \(promised) | \(actual) | \(ok ? "yes" : "**LOST / DIFFERS**") |"
    }

    func testHEIFSaveRoundTripAndOrientation() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("luma-save-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        var rows: [String] = []
        var coreFailures: [String] = []
        func check(_ ok: Bool, _ name: String) { if !ok { coreFailures.append(name) } }

        // Orientation 1: upright pixels, as after straightening.
        let meta1 = meta(1)
        let r1 = writeAndRead(try makeImage(96, 64), meta1, tmp.appendingPathComponent("upright.heic"))
        let w = num(r1.props[kCGImagePropertyPixelWidth as String]).map { Int($0.rounded()) }
        let h = num(r1.props[kCGImagePropertyPixelHeight as String]).map { Int($0.rounded()) }
        let dimsOK = w == 96 && h == 64 && r1.image?.width == 96 && r1.image?.height == 64
        rows.append(line("write + read", "HEIF decoded", r1.ok ? (r1.image != nil ? "decoded" : "no image") : "write failed", r1.ok && r1.image != nil))
        rows.append(line("pixel dimensions", "96 x 64", "props \(w.map(String.init) ?? "nil") x \(h.map(String.init) ?? "nil"), decoded \(r1.image?.width ?? 0) x \(r1.image?.height ?? 0)", dimsOK))
        check(dimsOK, "dimensions")

        let cs = colorSpaceName(r1.image)
        rows.append(line("decoded colour space", "Display P3 (kCGColorSpaceDisplayP3)", cs, isDisplayP3(cs)))
        check(isDisplayP3(cs), "colour space")

        let model = str(r1.props[kCGImagePropertyColorModel as String]) ?? "nil"
        rows.append(line("ColorModel", "RGB", model, model == "RGB"))
        check(model == "RGB", "ColorModel")

        let profile = str(r1.props[kCGImagePropertyProfileName as String]) ?? "nil"
        rows.append(line("ProfileName", "Display P3", profile, profile == "Display P3"))
        check(profile == "Display P3", "ProfileName")

        let o1 = num(r1.props[kCGImagePropertyOrientation as String]).map { Int($0.rounded()) }
        rows.append(line("orientation after straightening", "1", o1.map(String.init) ?? "nil", o1 == 1))
        check(o1 == 1, "orientation 1")

        let iso = num(r1.exif[kCGImagePropertyExifISOSpeedRatings as String])
        rows.append(line("EXIF ISO", "800", iso.map { String(format: "%.0f", $0) } ?? "nil", iso != nil && abs(iso! - 800) < 0.5))
        check(iso != nil && abs(iso! - 800) < 0.5, "ISO")

        let exposure = num(r1.exif[kCGImagePropertyExifExposureTime as String])
        rows.append(line("EXIF exposure time", String(format: "%.6f", 1.0 / 60.0), exposure.map { String(format: "%.6f", $0) } ?? "nil", exposure != nil && abs(exposure! - 1.0 / 60.0) < 1e-5))
        check(exposure != nil && abs(exposure! - 1.0 / 60.0) < 1e-5, "exposure")

        let focal = num(r1.exif[kCGImagePropertyExifFocalLength as String])
        rows.append(line("EXIF focal length", "6.86 mm", focal.map { String(format: "%.3f mm", $0) } ?? "nil", focal != nil && abs(focal! - 6.86) < 0.02))
        check(focal != nil && abs(focal! - 6.86) < 0.02, "focal length")

        let lens = str(r1.exif[kCGImagePropertyExifLensModel as String]) ?? "nil"
        rows.append(line("EXIF lens model", meta1.lensName, lens, lens == meta1.lensName))
        check(lens == meta1.lensName, "lens model")

        let wantDate = PhotoEncoder.exifDateString(fixedDate)
        let date = str(r1.exif[kCGImagePropertyExifDateTimeOriginal as String]) ?? "nil"
        rows.append(line("EXIF dateTimeOriginal", wantDate, date, date == wantDate))
        check(date == wantDate, "date")

        let comment = str(r1.exif[kCGImagePropertyExifUserComment as String]) ?? "nil"
        rows.append(line("EXIF userComment (photo note)", "Luma engine - Photo", comment, comment == "Luma engine - Photo"))
        check(comment == "Luma engine - Photo", "userComment")

        let software = str(r1.tiff[kCGImagePropertyTIFFSoftware as String]) ?? "nil"
        rows.append(line("TIFF Software", "Luma 1.0.1", software, software == "Luma 1.0.1"))
        check(software == "Luma 1.0.1", "software")

        // Orientation 6: portrait shot not straightened keeps landscape pixels
        // and an EXIF tag that tells the viewer to turn them.
        let r6 = writeAndRead(try makeImage(120, 90), meta(6), tmp.appendingPathComponent("portrait.heic"))
        let w6 = num(r6.props[kCGImagePropertyPixelWidth as String]).map { Int($0.rounded()) }
        let h6 = num(r6.props[kCGImagePropertyPixelHeight as String]).map { Int($0.rounded()) }
        let o6 = num(r6.props[kCGImagePropertyOrientation as String]).map { Int($0.rounded()) }
        let cs6 = colorSpaceName(r6.image)
        let note6 = str(r6.exif[kCGImagePropertyExifUserComment as String]) ?? "nil"
        let o6OK = w6 == 120 && h6 == 90 && o6 == 6 && isDisplayP3(cs6) && note6 == "Luma engine - Photo"
        check(o6OK, "orientation 6 portrait")
        rows.append(line("orientation 6, portrait not straightened", "raw 120 x 90, EXIF 6, Display P3, note kept",
                         "raw \(w6.map(String.init) ?? "nil") x \(h6.map(String.init) ?? "nil"), orientation \(o6.map(String.init) ?? "nil"), \(cs6), note \"\(note6)\"", o6OK))

        var display = "not available"
        if let source = CGImageSourceCreateWithURL(tmp.appendingPathComponent("portrait.heic") as CFURL, nil) {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 512]
            if let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                display = "\(thumb.width) x \(thumb.height)"
                let ok = thumb.width == 90 && thumb.height == 120
                check(ok, "orientation 6 displayed size")
                rows.append(line("orientation 6 displayed size", "90 x 120", display, ok))
            } else {
                rows.append(line("orientation 6 displayed size", "90 x 120", "thumbnail failed", false))
            }
        }

        // DNG: measure only if this ImageIO can write one.
        let dngURL = tmp.appendingPathComponent("test.dng")
        var dngText: String
        let writableTypes = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        if writableTypes.contains("com.adobe.raw-image"),
           let destination = CGImageDestinationCreateWithURL(dngURL as CFURL, "com.adobe.raw-image" as CFString, 1, nil) {
            let props: [CFString: Any] = [kCGImagePropertyOrientation: 1,
                                          kCGImagePropertyColorModel: "RGB",
                                          kCGImagePropertyProfileName: "Display P3",
                                          kCGImagePropertyExifDictionary: dict(PhotoEncoder.heifProperties(meta1)[kCGImagePropertyExifDictionary]),
                                          kCGImagePropertyTIFFDictionary: dict(PhotoEncoder.heifProperties(meta1)[kCGImagePropertyTIFFDictionary])]
            CGImageDestinationAddImage(destination, try makeImage(96, 64), props as CFDictionary)
            if CGImageDestinationFinalize(destination), let source = CGImageSourceCreateWithURL(dngURL as CFURL, nil) {
                let p = dict(CGImageSourceCopyPropertiesAtIndex(source, 0, nil))
                let dw = num(p[kCGImagePropertyPixelWidth as String]).map { Int($0.rounded()) }
                let dh = num(p[kCGImagePropertyPixelHeight as String]).map { Int($0.rounded()) }
                let dcs = colorSpaceName(CGImageSourceCreateImageAtIndex(source, 0, nil))
                let dOrientation = num(p[kCGImagePropertyOrientation as String]).map { Int($0.rounded()) }
                let ok = dw == 96 && dh == 64 && dOrientation == 1 && isDisplayP3(dcs)
                dngText = "ImageIO accepted UTType.dng: read back \(dw.map(String.init) ?? "nil") x \(dh.map(String.init) ?? "nil"), orientation \(dOrientation.map(String.init) ?? "nil"), colour \(dcs)."
                rows.append(line("DNG round-trip", "96 x 64, orientation 1, Display P3", "\(dw.map(String.init) ?? "nil") x \(dh.map(String.init) ?? "nil"), orientation \(dOrientation.map(String.init) ?? "nil"), \(dcs)", ok))
                check(ok, "DNG round-trip")
            } else {
                dngText = "ImageIO created a DNG destination but could not finalize it; no DNG round-trip measured."
            }
        } else {
            dngText = "ImageIO writable types do not include DNG (com.adobe.raw-image); the workspace has no DNG writer, so no DNG round-trip is measured."
        }

        let report = ([
            "The app's HEIF writer (`PhotoEncoder.writeHEIF`) through the real ImageIO encoder and decoder. A 96 x 64 Display P3 image carried ISO 800, 1/60 s, 6.86 mm, the lens name, date 2026-05-28 20:26:40 and note \"Luma engine - Photo\". A 120 x 90 image carried orientation 6.",
            "",
            "| field | promised | read back | survived |",
            "| --- | --- | --- | --- |"
        ] + rows + [
            "",
            "- Core failures: \(coreFailures.isEmpty ? "none" : coreFailures.joined(separator: ", ")).",
            "- Orientation 1 (straightened): \(o1 == 1 ? "kept" : "not kept"). Orientation 6 (portrait not straightened): \(o6OK ? "kept, displays \(display)" : "not kept").",
            "- DNG: \(dngText)",
            "- Per-shot `sourceNote` and `mergeNote` are not in the HEIF; they live in Luma's ShotLibrary JSON index. Only the fields above are embedded."
        ]).joined(separator: "\n")
        PictureReport.section("Save round-trip", report)

        XCTAssertTrue(r1.ok, "PhotoEncoder.writeHEIF failed")
        XCTAssertTrue(coreFailures.isEmpty, "Save round-trip lost values: \(coreFailures.joined(separator: ", ")); see report")
    }
}
#endif
