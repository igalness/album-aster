import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Reads one image file's metadata header through ImageIO into a media item.
/// Shared by the folder source and the Apple Photos header pass. Only the
/// header is read: the image itself is never decoded, and the file is never
/// written to.
public enum FileHeaderReader {
    /// Image types ImageIO can read on this Mac: JPEG, HEIC, TIFF, PNG and
    /// every RAW format macOS supports.
    static let readableTypes: [UTType] = (CGImageSourceCopyTypeIdentifiers() as? [String] ?? []).compactMap(UTType.init)

    /// Whether `url` names a file ImageIO can read, judged by its extension.
    public static func isImageFile(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) else { return false }
        return readableTypes.contains { type.conforms(to: $0) }
    }

    /// Whether `url` names a RAW file.
    public static func isRAWFile(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .rawImage) ?? false
    }

    /// The item for one image file, with `id` as its source item ID, or `nil`
    /// when the file is not an image ImageIO can read.
    public static func item(at url: URL, id: String) -> MediaItem? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any]
        else { return nil }
        var item = item(from: properties, id: id)
        item.fileName = url.lastPathComponent
        item.fileFormat = url.pathExtension.isEmpty ? nil : url.pathExtension.uppercased()
        item.fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        return item
    }

    /// The item for an image file's bytes (an Apple Photos original), reading
    /// only its properties.
    public static func item(data: Data, id: String) -> MediaItem? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any]
        else { return nil }
        var item = item(from: properties, id: id)
        item.fileSize = Int64(data.count)
        if let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }) {
            item.fileFormat = type.preferredFilenameExtension?.uppercased()
        }
        return item
    }

    /// Maps an ImageIO property dictionary to a media item.
    public static func item(from properties: [CFString: Any], id: String) -> MediaItem {
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let aux = properties[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] ?? [:]
        let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]

        var item = MediaItem(sourceItemId: id, kind: .photo)
        item.makeRaw = string(tiff[kCGImagePropertyTIFFMake])
        item.modelRaw = string(tiff[kCGImagePropertyTIFFModel])
        item.lens = nonBlank(string(exif[kCGImagePropertyExifLensModel]) ?? string(aux[kCGImagePropertyExifAuxLensModel]))
        item.captureDate = exifDate(string(exif[kCGImagePropertyExifDateTimeOriginal])
            ?? string(exif[kCGImagePropertyExifDateTimeDigitized]) ?? string(tiff[kCGImagePropertyTIFFDateTime]))
        item.orientation = (properties[kCGImagePropertyOrientation] as? NSNumber).map { $0.stringValue }

        item.focalLength = positive(exif[kCGImagePropertyExifFocalLength])
        item.focalLength35 = positive(exif[kCGImagePropertyExifFocalLenIn35mmFilm])
        item.aperture = positive(exif[kCGImagePropertyExifFNumber])
        item.exposureTime = positive(exif[kCGImagePropertyExifExposureTime])
        item.iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.intValue
        // Bit 0 of the EXIF flash value says whether it fired.
        item.flashFired = (exif[kCGImagePropertyExifFlash] as? NSNumber).map { $0.intValue & 1 == 1 }

        if let latitude = double(gps[kCGImagePropertyGPSLatitude]), let longitude = double(gps[kCGImagePropertyGPSLongitude]) {
            item.latitude = string(gps[kCGImagePropertyGPSLatitudeRef]) == "S" ? -latitude : latitude
            item.longitude = string(gps[kCGImagePropertyGPSLongitudeRef]) == "W" ? -longitude : longitude
        }
        item.width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
        item.height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue

        var attributes: [String: AttributeValue] = [:]
        if let altitude = double(gps[kCGImagePropertyGPSAltitude]) {
            attributes["altitude"] = .double(string(gps[kCGImagePropertyGPSAltitudeRef]) == "1" ? -altitude : altitude)
        }
        if let direction = double(gps[kCGImagePropertyGPSImgDirection]) { attributes["direction"] = .double(direction) }
        if let serial = nonBlank(string(exif[kCGImagePropertyExifBodySerialNumber]) ?? string(aux[kCGImagePropertyExifAuxSerialNumber])) {
            attributes["serialNumber"] = .text(serial)
        }
        if let distance = positive(exif[kCGImagePropertyExifSubjectDistance]) { attributes["focusDistance"] = .double(distance) }
        if let bias = double(exif[kCGImagePropertyExifExposureBiasValue]) { attributes["exposureBias"] = .double(bias) }
        if let program = exif[kCGImagePropertyExifExposureProgram] as? NSNumber { attributes["exposureProgram"] = .text(program.stringValue) }
        if let metering = exif[kCGImagePropertyExifMeteringMode] as? NSNumber { attributes["meteringMode"] = .text(metering.stringValue) }
        if let lensMake = nonBlank(string(exif[kCGImagePropertyExifLensMake])) { attributes["lensMake"] = .text(lensMake) }
        // M33-01: the photo's maximum aperture (APEX in the file) and the lens specification.
        let specification = (exif[kCGImagePropertyExifLensSpecification] as? [NSNumber]).flatMap { MaximumAperture.Specification($0.map(\.doubleValue)) }
        attributes.merge(MaximumAperture.attributes(maximum: MaximumAperture.fNumber(apex: double(exif[kCGImagePropertyExifMaxApertureValue])),
                                                    specification: specification)) { _, new in new }
        item.attributes = attributes
        return item
    }

    /// "2019:05:01 10:00:00" → "2019-05-01T10:00:00", the store's format.
    static func exifDate(_ raw: String?) -> String? {
        guard let raw = nonBlank(raw), raw.count >= 19 else { return nil }
        var characters = Array(raw.prefix(19))
        guard characters[4] == ":" || characters[4] == "-", characters[10] == " " || characters[10] == "T" else { return nil }
        characters[4] = "-"
        characters[7] = "-"
        characters[10] = "T"
        return String(characters)
    }

    private static func string(_ value: Any?) -> String? { value as? String }
    private static func double(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
    private static func positive(_ value: Any?) -> Double? { double(value).flatMap { $0 > 0 ? $0 : nil } }
    private static func nonBlank(_ s: String?) -> String? { CleanUp.nonBlank(s) }
}
