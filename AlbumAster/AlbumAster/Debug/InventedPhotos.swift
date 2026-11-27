#if DEBUG
// Debug builds only.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Invented photographs for rendered screens and UI tests (M15-07): a sky,
/// a sun and two lines of hills in a different light for each, saved as JPEGs
/// with a capture date and a camera, so a folder of them scans like a real one.
/// Nothing in them comes from anyone's library.
enum InventedPhotos {
    /// Writes `count` photos into `folder` (made if needed), a few months apart
    /// from 2019, every third one a portrait. Returns the folder.
    @discardableResult
    static func write(into folder: URL, count: Int = 12) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<count {
            let portrait = index % 3 == 2
            let image = picture(index, width: portrait ? 1200 : 1600, height: portrait ? 1600 : 1067)
            let month = index * 3
            let date = String(format: "%04d:%02d:%02d 10:%02d:00", 2019 + month / 12, month % 12 + 1, 3 + index, index)
            let properties: [CFString: Any] = [
                kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: date],
                kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "FUJIFILM", kCGImagePropertyTIFFModel: "X-T3"],
            ]
            let url = folder.appending(path: String(format: "DSCF%04d.JPG", 1000 + index))
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
            CGImageDestinationFinalize(destination)
        }
        return folder
    }

    /// Light for each picture: sky top, sky bottom, sun, far hills, near hills.
    private static let palettes: [[UInt32]] = [
        [0x2B5D8C, 0xF2C38B, 0xFFF1C9, 0x5C6B73, 0x2F3A2F],
        [0x0E2A47, 0x6E4A7E, 0xF7D6A0, 0x3B3355, 0x1C1A2B],
        [0x7FB3D5, 0xD6EAF8, 0xFFFFFF, 0x7A9A7E, 0x3E5641],
        [0xE07A5F, 0xF4D35E, 0xFFF8E7, 0x8D6A5A, 0x4A3B35],
        [0x1B3A4B, 0x99C1B9, 0xF1E9DA, 0x52796F, 0x2D3E40],
        [0x5E3A87, 0xF28F6B, 0xFFE3B3, 0x6B4E71, 0x2E2440],
    ]

    private static func picture(_ index: Int, width: Int, height: Int) -> CGImage {
        let palette = palettes[index % palettes.count].map { hex in
            CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let w = CGFloat(width), h = CGFloat(height)
        let sky = CGGradient(colorsSpace: space, colors: [palette[1], palette[0]] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: h), options: [])
        let sunX = w * (0.25 + 0.5 * CGFloat((index * 37) % 10) / 10), sunY = h * 0.55
        context.setFillColor(palette[2])
        context.fillEllipse(in: CGRect(x: sunX - w * 0.07, y: sunY - w * 0.07, width: w * 0.14, height: w * 0.14))
        for (layer, base) in [(3, 0.42), (4, 0.26)] {
            context.setFillColor(palette[layer])
            context.move(to: .zero)
            for step in 0...24 {
                let x = w * CGFloat(step) / 24
                let wave = sin(Double(step) * (0.5 + Double(layer) * 0.17) + Double(index)) * 0.06
                context.addLine(to: CGPoint(x: x, y: h * CGFloat(base + wave)))
            }
            context.addLine(to: CGPoint(x: w, y: 0))
            context.closePath()
            context.fillPath()
        }
        return context.makeImage()!
    }
}
#endif
