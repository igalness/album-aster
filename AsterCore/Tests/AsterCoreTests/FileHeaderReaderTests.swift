import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AsterCore

/// Writes a small image with the given ImageIO properties.
func writeSampleImage(to url: URL, type: UTType, properties: [CFString: Any] = [:], width: Int = 64, height: Int = 48) throws {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(CGColor(red: 0.1, green: 0.76, blue: 0.85, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = context.makeImage()!
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
}

var nikonProperties: [CFString: Any] { [
    kCGImagePropertyTIFFDictionary: [
        kCGImagePropertyTIFFMake: "NIKON CORPORATION",
        kCGImagePropertyTIFFModel: "NIKON D610",
    ],
    kCGImagePropertyExifDictionary: [
        kCGImagePropertyExifDateTimeOriginal: "2019:05:01 10:00:00",
        kCGImagePropertyExifFocalLength: 24.0,
        kCGImagePropertyExifFocalLenIn35mmFilm: 24,
        kCGImagePropertyExifFNumber: 4.0,
        kCGImagePropertyExifExposureTime: 0.004,
        kCGImagePropertyExifISOSpeedRatings: [200],
        kCGImagePropertyExifFlash: 16,
        kCGImagePropertyExifLensModel: "TAMRON SP 24-70mm F/2.8 Di VC USD G2 A032N",
    ],
    kCGImagePropertyGPSDictionary: [
        kCGImagePropertyGPSLatitude: 41.8383,
        kCGImagePropertyGPSLatitudeRef: "N",
        kCGImagePropertyGPSLongitude: 23.4885,
        kCGImagePropertyGPSLongitudeRef: "E",
        kCGImagePropertyGPSAltitude: 925.0,
    ],
] }

@Suite struct FileHeaderReaderTests {
    @Test func readsCameraExposureDateAndGPSFromAJPEG() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let url = temp.url.appending(path: "DSC_0001.JPG")
        try writeSampleImage(to: url, type: .jpeg, properties: nikonProperties)

        let item = try #require(FileHeaderReader.item(at: url, id: "DSC_0001.JPG"))
        #expect(item.sourceItemId == "DSC_0001.JPG")
        #expect(item.kind == .photo)
        #expect(item.makeRaw == "NIKON CORPORATION")
        #expect(item.modelRaw == "NIKON D610")
        #expect(item.lens == "TAMRON SP 24-70mm F/2.8 Di VC USD G2 A032N")
        #expect(item.captureDate == "2019-05-01T10:00:00")
        #expect(item.focalLength == 24)
        #expect(item.focalLength35 == 24)
        #expect(item.aperture == 4)
        #expect(item.exposureTime == 0.004)
        #expect(item.iso == 200)
        #expect(item.flashFired == false)
        #expect(abs((item.latitude ?? 0) - 41.8383) < 0.0001)
        #expect(abs((item.longitude ?? 0) - 23.4885) < 0.0001)
        #expect(item.attributes["altitude"] == .double(925))
        #expect(item.width == 64 && item.height == 48)
        #expect(item.fileName == "DSC_0001.JPG")
        #expect(item.fileFormat == "JPG")
        #expect((item.fileSize ?? 0) > 0)
    }

    @Test func southAndWestAreNegative() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let url = temp.url.appending(path: "south.jpg")
        try writeSampleImage(to: url, type: .jpeg, properties: [kCGImagePropertyGPSDictionary: [
            kCGImagePropertyGPSLatitude: 33.86, kCGImagePropertyGPSLatitudeRef: "S",
            kCGImagePropertyGPSLongitude: 151.21, kCGImagePropertyGPSLongitudeRef: "W",
        ]])
        let item = try #require(FileHeaderReader.item(at: url, id: "south.jpg"))
        #expect(item.latitude.map { $0 < 0 } == true)
        #expect(item.longitude.map { $0 < 0 } == true)
    }

    @Test(arguments: [(UTType.heic, "IMG_0001.HEIC"), (.tiff, "scan.tif"), (.png, "shot.png")])
    func readsOtherFormats(type: UTType, name: String) throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let url = temp.url.appending(path: name)
        try writeSampleImage(to: url, type: type, properties: nikonProperties)
        let item = try #require(FileHeaderReader.item(at: url, id: name))
        #expect(item.width == 64)
        #expect(item.fileFormat == (name as NSString).pathExtension.uppercased())
        if type != .png {
            #expect(item.modelRaw == "NIKON D610", "\(name)")
        }
    }

    @Test func aFileWithNoMetadataIsStillAPhoto() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let url = temp.url.appending(path: "plain.png")
        try writeSampleImage(to: url, type: .png)
        let item = try #require(FileHeaderReader.item(at: url, id: "plain.png"))
        #expect(item.kind == .photo)
        #expect(item.makeRaw == nil && item.modelRaw == nil && item.captureDate == nil)
        #expect(item.latitude == nil && item.focalLength == nil)
        #expect(item.width == 64)
    }

    @Test func notAnImageGivesNothing() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let url = temp.url.appending(path: "notes.jpg")
        try Data("not an image".utf8).write(to: url)
        #expect(FileHeaderReader.item(at: url, id: "notes.jpg") == nil)
    }

    @Test func knowsImageExtensionsIncludingRAW() {
        for ext in ["jpg", "JPEG", "heic", "tif", "png", "nef", "raf", "cr2", "cr3", "arw", "dng", "orf", "rw2"] {
            #expect(FileHeaderReader.isImageFile(URL(filePath: "/x/a.\(ext)")), "\(ext)")
        }
        for ext in ["mov", "txt", "xmp", "lrcat"] {
            #expect(!FileHeaderReader.isImageFile(URL(filePath: "/x/a.\(ext)")), "\(ext)")
        }
    }

    @Test func readingLeavesTheFileUnchanged() throws {
        let temp = try TemporaryDirectory()
        defer { temp.cleanUp() }
        let url = temp.url.appending(path: "a.jpg")
        try writeSampleImage(to: url, type: .jpeg, properties: nikonProperties)
        let old = Date(timeIntervalSince1970: 1_500_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
        let before = try Data(contentsOf: url)
        _ = FileHeaderReader.item(at: url, id: "a.jpg")
        #expect(try Data(contentsOf: url) == before)
        let after = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        #expect(after == old)
    }
}
