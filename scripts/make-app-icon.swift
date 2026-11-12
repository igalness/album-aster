#!/usr/bin/env swift
// Draws the app icon: the eight-petal aster mark from the sources screen
// (design/boards/Main.dc.html), cyan petals and a paper-coloured centre on
// the black ground, in every macOS size, into AppIcon.appiconset.
//
//     swift scripts/make-app-icon.swift AlbumAster/AlbumAster/Assets.xcassets/AppIcon.appiconset
import AppKit

let out = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func color(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

func render(_ pixels: Int) -> Data {
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(pixels) / 1024
    // macOS icon grid: an 824-point rounded square centred in 1024.
    let body = CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    ctx.addPath(CGPath(roundedRect: body, cornerWidth: 185 * s, cornerHeight: 185 * s, transform: nil))
    ctx.setFillColor(color(0x111111))
    ctx.fillPath()
    // The mark on a 24-unit grid, scaled to 600 points across.
    let unit = 600 * s / 24
    let centre = CGPoint(x: 512 * s, y: 512 * s)
    ctx.setFillColor(color(0x19C3D9))
    for index in 0..<8 {
        ctx.saveGState()
        ctx.translateBy(x: centre.x, y: centre.y)
        ctx.rotate(by: CGFloat(index) * .pi / 4)
        ctx.fillEllipse(in: CGRect(x: -1.6 * unit, y: 7 * unit - 4 * unit, width: 3.2 * unit, height: 8 * unit))
        ctx.restoreGState()
    }
    ctx.setFillColor(color(0xF3F1EC))
    ctx.fillEllipse(in: CGRect(x: centre.x - 3 * unit, y: centre.y - 3 * unit, width: 6 * unit, height: 6 * unit))
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try render(points * scale).write(to: out.appending(path: name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: out.appending(path: "Contents.json"))
try Data(#"{"info":{"author":"xcode","version":1}}"#.utf8).write(to: out.deletingLastPathComponent().appending(path: "Contents.json"))
print("wrote \(images.count) icons to \(out.path)")
