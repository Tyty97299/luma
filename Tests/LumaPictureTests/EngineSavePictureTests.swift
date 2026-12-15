#if canImport(ImageIO) && canImport(CoreImage) && canImport(UniformTypeIdentifiers)
import XCTest
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import LumaMath

/// The save path through the real ImageIO HEIF encoder and decoder.
///
/// This test needs no GPU: it checks what the file actually carries after a
/// write and a read back. Every promised value is printed in the report, and a
/// value that ImageIO drops is named instead of being quietly accepted.
final class EngineSavePictureTests: XCTestCase {
    private let fixedDate = Date(timeIntervalSince1970: 1_780_000_000)

    private func makeP3Image(width: Int, height: Int) throws -> CGImage {
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
              let context = CGContext(data: nil,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: width * 4,
                                      space: space,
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

    private func metadata(orientation: UInt32) -> PhotoNoteMetadata {
        PhotoNoteMetadata(iso: 800,
                          exposureSeconds: 1.0 / 60.0,
                          focalLengthMM: 6.86,
                          lensName: "iPhone 16 Pro back camera 6.765mm f/1.78",
                          modeTitle: "Photo",
                          orientation: orientation,
                          date: fixedDate)
    }

    private func dictionary(_ value: Any?) -> [CFString: Any] {
        if let d = value as? [CFString: Any] { return d }
        if let d = value as? NSDictionary {
            var out: [CFString: Any] = [:]
            for (key, item) in d {
                if let key = key as? CFString { out[key] = item }
                else if let key = key as? String { out[key] = item }
            }
            return out
        }
        return [:]
    }

    private func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        if let a = value as? [Any] { return a.compactMap { ($0 as? NSNumber)?.doubleValue }.first }
        if let a = value as? NSArray { return a.compactMap { ($0 as? NSNumber)?.doubleValue }.first }
        return nil
    }

    private func text(_ value: Any?) -> String? {
        if let s = value as? String {
            return s.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
        }
        if let data = value as? Data {
            var bytes = [UInt8](data)
            // EXIF UserComment can carry a character-code prefix before the text.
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

    private func colorSpaceName(_ image: CGImage?) -> String {
        guard let space = image?.colorSpace else { return "nil" }
        return (CGColorSpaceCopyName(space) as String?) ?? "unnamed (model \(space.model.rawValue))"
    }

    private struct EncodedRead {
        var props: [CFString: Any]
        var exif: [CFString: Any]
        var tiff: [CFString: Any]
        var decoded: CGImage?
        var writeOkay: Bool
    }

    private func writeAndRead(_ image: CGImage, metadata: PhotoNoteMetadata, url: URL) -> EncodedRead {
        var writeOkay = false
        do {
            try PhotoEncoder.writeHEIF(image, to: url, metadata: metadata)
            writeOkay = true
        } catch {
            writeOkay = false
        }
        guard writeOkay, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return EncodedRead(props: [:], exif: [:], tiff: [:], decoded: nil, writeOkay: writeOkay)
        }
        let props = dictionary(CGImageSourceCopyPropertiesAtIndex(source, 0, nil))
        return EncodedRead(props: props,
                           exif: dictionary(props[kCGImagePropertyExifDictionary]),
                           tiff: dictionary(props[kCGImagePropertyTIFFDictionary]),
                           decoded: CGImageSourceCreateImageAtIndex(source, 0, nil),
                           writeOkay: true)
    }

    private func row(_ field: String, promised: String, actual: String, survived: Bool) -> String {
        "| \(field) | \(promised) | \(actual) | \(survived ? "yes" : "**LOST / DIFFERS**") |"
    }

    func testHEIFSaveRoundTripAndOrientation() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-save-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let upright = try makeP3Image(width: 96, height: 64)
        let meta1 = metadata(orientation: 1)
        let url1 = tmp.appendingPathComponent("upright.heic")
        let read1 = writeAndRead(upright, metadata: meta1, url: url1)

        var rows: [String] = []
        let lost: [String] = []
        var coreFailures: [String] = []
        func checkCore(_ ok: Bool, _ name: String) {
            if !ok { coreFailures.append(name) }
        }
        rows.append(row("write + read", "HEIF written and read back",
                        read1.writeOkay ? (read1.decoded != nil ? "decoded" : "no image") : "write failed",
                        read1.writeOkay && read1.decoded != nil))
        let width = number(read1.props[kCGImagePropertyPixelWidth]).map { Int($0.rounded()) }
        let height = number(read1.props[kCGImagePropertyPixelHeight]).map { Int($0.rounded()) }
        let decodedW = read1.decoded?.width
        let decodedH = read1.decoded?.height
        let dimsOK = width == 96 && height == 64 && decodedW == 96 && decodedH == 64
        rows.append(row("pixel dimensions", "96 x 64",
                        "props \(width.map(String.init) ?? "nil") x \(height.map(String.init) ?? "nil"), decoded \(decodedW.map(String.init) ?? "nil") x \(decodedH.map(String.init) ?? "nil")",
                        dimsOK))
        checkCore(dimsOK, "dimensions")

        let cs1 = colorSpaceName(read1.decoded)
        let csOK = cs1 == "Display P3"
        rows.append(row("decoded colour space", "Display P3", cs1, csOK))
        checkCore(csOK, "colour space")

        let colorModel = text(read1.props[kCGImagePropertyColorModel]) ?? "nil"
        let colorModelOK = colorModel == "RGB"
        rows.append(row("kCGImagePropertyColorModel", "RGB", colorModel, colorModelOK))
        checkCore(colorModelOK, "color model")

        let profile = text(read1.props[kCGImagePropertyProfileName]) ?? "nil"
        let profileOK = profile == "Display P3"
        rows.append(row("kCGImagePropertyProfileName", "Display P3", profile, profileOK))
        checkCore(profileOK, "profile name")

        let orientation1 = number(read1.props[kCGImagePropertyOrientation]).map { Int($0.rounded()) }
        let orientation1OK = orientation1 == 1
        rows.append(row("orientation after straightening", "1", orientation1.map(String.init) ?? "nil", orientation1OK))
        checkCore(orientation1OK, "orientation 1")

        let iso = number(read1.exif[kCGImagePropertyExifISOSpeedRatings])
        let isoOK = iso != nil && abs(iso! - 800) < 0.5
        rows.append(row("EXIF ISO", "800", iso.map { String(format: "%.0f", $0) } ?? "nil", isoOK))
        checkCore(isoOK, "ISO")

        let exposure = number(read1.exif[kCGImagePropertyExifExposureTime])
        let exposureOK = exposure != nil && abs(exposure! - 1.0 / 60.0) < 1e-5
        rows.append(row("EXIF exposure time", String(format: "%.6f", 1.0 / 60.0),
                        exposure.map { String(format: "%.6f", $0) } ?? "nil", exposureOK))
        checkCore(exposureOK, "exposure")

        let focal = number(read1.exif[kCGImagePropertyExifFocalLength])
        let focalOK = focal != nil && abs(focal! - 6.86) < 0.02
        rows.append(row("EXIF focal length", "6.86 mm", focal.map { String(format: "%.3f mm", $0) } ?? "nil", focalOK))
        checkCore(focalOK, "focal length")

        let lens = text(read1.exif[kCGImagePropertyExifLensModel]) ?? "nil"
        let lensOK = lens == meta1.lensName
        rows.append(row("EXIF lens model", meta1.lensName, lens, lensOK))
        checkCore(lensOK, "lens model")

        let expectedDate = PhotoEncoder.exifDateString(fixedDate)
        let date = text(read1.exif[kCGImagePropertyExifDateTimeOriginal]) ?? "nil"
        let dateOK = date == expectedDate
        rows.append(row("EXIF dateTimeOriginal", expectedDate, date, dateOK))
        checkCore(dateOK, "date")

        let comment = text(read1.exif[kCGImagePropertyExifUserComment]) ?? "nil"
        let commentOK = comment == "Luma engine · Photo"
        rows.append(row("EXIF userComment (photo note)", "Luma engine · Photo", comment, commentOK))
        checkCore(commentOK, "userComment")

        let software = text(read1.tiff[kCGImagePropertyTIFFSoftware]) ?? "nil"
        let softwareOK = software == "Luma 1.0.1"
        rows.append(row("TIFF Software", "Luma 1.0.1", software, softwareOK))
        checkCore(softwareOK, "software")

        // Orientation 6: a portrait shot that was not straightened keeps its
        // landscape sensor pixels and tells the viewer to turn them.
        let portraitSource = try makeP3Image(width: 120, height: 90)
        let meta6 = metadata(orientation: 6)
        let url6 = tmp.appendingPathComponent("portrait.heic")
        let read6 = writeAndRead(portraitSource, metadata: meta6, url: url6)
        let w6 = number(read6.props[kCGImagePropertyPixelWidth]).map { Int($0.rounded()) }
        let h6 = number(read6.props[kCGImagePropertyPixelHeight]).map { Int($0.rounded()) }
        let o6 = number(read6.props[kCGImagePropertyOrientation]).map { Int($0.rounded()) }
        let cs6 = colorSpaceName(read6.decoded)
        let comment6 = text(read6.exif[kCGImagePropertyExifUserComment]) ?? "nil"
        let o6OK = w6 == 120 && h6 == 90 && o6 == 6 && cs6 == "Display P3" && comment6 == "Luma engine · Photo"
        checkCore(o6OK, "orientation 6 portrait")
        rows.append(row("orientation 6, portrait not straightened",
                        "raw pixels 120 x 90, EXIF orientation 6, Display P3, note kept",
                        "raw \(w6.map(String.init) ?? "nil") x \(h6.map(String.init) ?? "nil"), orientation \(o6.map(String.init) ?? "nil"), \(cs6), note \"\(comment6)\", write \(read6.writeOkay)",
                        o6OK))

        var displayNote = "not available"
        if let source = CGImageSourceCreateWithURL(url6 as CFURL, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 512
            ]
            if let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                let displayOK = thumb.width == 90 && thumb.height == 120
                displayNote = "\(thumb.width) x \(thumb.height)"
                checkCore(displayOK, "orientation 6 displayed dimensions")
                rows.append(row("orientation 6 displayed size (viewer turns it)", "90 x 120", displayNote, displayOK))
            } else {
                displayNote = "thumbnail failed"
                rows.append(row("orientation 6 displayed size (viewer turns it)", "90 x 120", displayNote, false))
            }
        }

        // DNG: only measure a round-trip if this ImageIO can actually write one.
        var dngText: String
        let dngURL = tmp.appendingPathComponent("test.dng")
        if let destination = CGImageDestinationCreateWithURL(dngURL as CFURL, UTType.dng.identifier, 1, nil) {
            let props: [CFString: Any] = [
                kCGImagePropertyOrientation: 1,
                kCGImagePropertyColorModel: "RGB",
                kCGImagePropertyProfileName: "Display P3",
                kCGImagePropertyExifDictionary: dictionary(PhotoEncoder.heifProperties(meta1)[kCGImagePropertyExifDictionary]),
                kCGImagePropertyTIFFDictionary: dictionary(PhotoEncoder.heifProperties(meta1)[kCGImagePropertyTIFFDictionary])
            ]
            CGImageDestinationAddImage(destination, upright, props as CFDictionary)
            if CGImageDestinationFinalize(destination),
               let source = CGImageSourceCreateWithURL(dngURL as CFURL, nil),
               let propsOut = dictionary(CGImageSourceCopyPropertiesAtIndex(source, 0, nil)) as [CFString: Any]? {
                let dw = number(propsOut[kCGImagePropertyPixelWidth]).map { Int($0.rounded()) }
                let dh = number(propsOut[kCGImagePropertyPixelHeight]).map { Int($0.rounded()) }
                let dngImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
                let dngCS = colorSpaceName(dngImage)
                let dngOrientation = number(propsOut[kCGImagePropertyOrientation]).map { Int($0.rounded()) }
                let dngOK = dw == 96 && dh == 64 && dngOrientation == 1 && dngCS == "Display P3"
                dngText = "ImageIO accepted UTType.dng: read back \(dw.map(String.init) ?? "nil") x \(dh.map(String.init) ?? "nil"), orientation \(dngOrientation.map(String.init) ?? "nil"), colour \(dngCS)."
                rows.append(row("DNG round-trip", "96 x 64, orientation 1, Display P3", "\(dw.map(String.init) ?? "nil") x \(dh.map(String.init) ?? "nil"), orientation \(dngOrientation.map(String.init) ?? "nil"), \(dngCS)", dngOK))
                checkCore(dngOK, "DNG round-trip")
            } else {
                dngText = "ImageIO created a DNG destination but could not finalize it; no DNG round-trip measured."
                if FileManager.default.fileExists(atPath: dngURL.path) {
                    let bytes = (try? FileManager.default.attributesOfItem(atPath: dngURL.path)[.size] as? Int) ?? 0
                    dngText += " File existed with \(bytes) bytes."
                }
            }
        } else {
            dngText = "ImageIO returned no DNG destination (CGImageDestinationCreateWithURL with UTType.dng is nil); the workspace has no DNG writer, so no DNG round-trip is measured."
        }

        let lostText = lost.isEmpty ? "none" : lost.joined(separator: ", ")
        let textReport = [
            "The save path through the real ImageIO HEIF encoder and decoder in this CI (`PhotoEncoder.writeHEIF`, the same function the engine calls). A synthetic 96 x 64 Display P3 image was written with ISO 800, 1/60 s, 6.86 mm, a lens name, the date 2026-05-29 and the note \"Luma engine · Photo\"; the file was read back with CGImageSource.",
            "",
            "| field | promised | read back | survived |",
            "| --- | --- | --- | --- |"
        ] + rows + [
            "",
            "- Colour space read back: **\(cs1)** (CGColorSpaceCopyName on the decoded CGImage).",
            "- Lost or differing values: \(lostText).",
            "- Core failures: \(coreFailures.isEmpty ? "none" : coreFailures.joined(separator: ", ")).",
            "- Orientation 1 after straightening: \(orientation1OK ? "kept" : "not kept"). Orientation 6 for a portrait shot not straightened: \(o6OK ? "kept (raw 120 x 90, displays \(displayNote))" : "not kept").",
            "- DNG: \(dngText)",
            "- Not in the file metadata: the per-shot `sourceNote` and `mergeNote` live in Luma's own ShotLibrary index (JSON), not in the HEIF; only the EXIF/TIFF fields above are embedded."
        ].joined(separator: "\n")
        PictureReport.section("Save round-trip", textReport)

        XCTAssertTrue(read1.writeOkay, "PhotoEncoder.writeHEIF failed")
        XCTAssertTrue(coreFailures.isEmpty, "Save round-trip lost values: \(coreFailures.joined(separator: ", ")); see report")
    }
}
#endif
