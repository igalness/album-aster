#!/usr/bin/env swift
// Draws the app icon, direction A "Glass Aster", round 2 (approved 1 December 2026):
// eight cyan petals around a paper-coloured centre on the app's black ground.
//
//     swift scripts/make-app-icon.swift <AppIcon.appiconset> <design icon folder> [<AppIcon.icon>]
//     swift scripts/make-app-icon.swift AlbumAster/AlbumAster/Assets.xcassets/AppIcon.appiconset ../design/icon \
//         AlbumAster/AlbumAster/AppIcon.icon
//
// It writes:
// - the three layers (ground, petals, centre) as flat SVG files, with no light, gloss or
//   shadow painted on, into the design icon folder, on the 1024 canvas below;
// - the flattened PNG set for AppIcon.appiconset, every macOS size: the fallback, which
//   macOS 15 shows and which must always be a correct flat mark on its own;
// - with a third argument, the layered Icon Composer file (M21-04): the ground as its
//   fill, the petals and the centre as two glass layers, petals below the centre.
//
// Geometry, on a 1024 canvas (spec-1.2.0, section 4):
// - the macOS icon body as before: 824 across, centred, corner radius 185;
// - eight petals, 45° apart, the first pointing straight up; each an ellipse 108 wide and
//   200 long, reaching from 100 to 300 from the middle;
// - a centre circle of radius 76, a gap of 24 to the petals;
// - ground #111111, petals #19C3D9, centre #F3F1EC.
import AppKit

struct Geometry {
    static let canvas: CGFloat = 1024
    static let bodySize: CGFloat = 824
    static let bodyCorner: CGFloat = 185
    static let petals = 8
    static let petalWidth: CGFloat = 108
    static let petalInner: CGFloat = 100
    static let petalOuter: CGFloat = 300
    static let centreRadius: CGFloat = 76
    static let ground: UInt32 = 0x111111
    static let petal: UInt32 = 0x19C3D9
    static let centre: UInt32 = 0xF3F1EC
}

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    print("usage: make-app-icon.swift <AppIcon.appiconset> <design icon folder> [<AppIcon.icon>]")
    exit(2)
}
let iconSet = URL(filePath: arguments[1], directoryHint: .isDirectory)
let layersFolder = URL(filePath: arguments[2], directoryHint: .isDirectory)
let composerFile = arguments.count > 3 ? URL(filePath: arguments[3], directoryHint: .isDirectory) : nil

func hex(_ value: UInt32) -> String { String(format: "#%06X", value) }

func color(_ value: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: 1)
}

// MARK: the three layers as vector files

/// SVG on a canvas of `size`, the mark scaled by `scale` about the middle (1 on the 1024 canvas).
func svg(_ body: String, size: CGFloat = Geometry.canvas) -> String {
    let s = Int(size)
    return """
        <?xml version="1.0" encoding="UTF-8"?>
        <svg xmlns="http://www.w3.org/2000/svg" width="\(s)" height="\(s)" viewBox="0 0 \(s) \(s)">
        \(body)
        </svg>

        """
}

func number(_ value: CGFloat) -> String {
    let rounded = (value * 1000).rounded() / 1000
    return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.3f", rounded)
}

/// The petals in SVG: each an ellipse centred halfway along its reach, rotated about the middle.
func petalsSVG(scale: CGFloat, size: CGFloat) -> String {
    let middle = size / 2
    let length = (Geometry.petalOuter - Geometry.petalInner) * scale
    let centreDistance = (Geometry.petalInner + Geometry.petalOuter) / 2 * scale
    let ellipses = (0..<Geometry.petals).map { index in
        // The first points straight up (SVG's y runs down).
        "  <ellipse cx=\"\(number(middle))\" cy=\"\(number(middle - centreDistance))\" rx=\"\(number(Geometry.petalWidth * scale / 2))\" "
            + "ry=\"\(number(length / 2))\" transform=\"rotate(\(index * 360 / Geometry.petals) \(number(middle)) \(number(middle)))\"/>"
    }
    return svg("<g fill=\"\(hex(Geometry.petal))\">\n" + ellipses.joined(separator: "\n") + "\n</g>", size: size)
}

func centreSVG(scale: CGFloat, size: CGFloat) -> String {
    let middle = size / 2
    return svg("<circle cx=\"\(number(middle))\" cy=\"\(number(middle))\" r=\"\(number(Geometry.centreRadius * scale))\" fill=\"\(hex(Geometry.centre))\"/>",
               size: size)
}

func groundSVG() -> String {
    let inset = (Geometry.canvas - Geometry.bodySize) / 2
    return svg("<rect x=\"\(number(inset))\" y=\"\(number(inset))\" width=\"\(number(Geometry.bodySize))\" height=\"\(number(Geometry.bodySize))\" "
               + "rx=\"\(number(Geometry.bodyCorner))\" ry=\"\(number(Geometry.bodyCorner))\" fill=\"\(hex(Geometry.ground))\"/>")
}

try FileManager.default.createDirectory(at: layersFolder, withIntermediateDirectories: true)
try groundSVG().write(to: layersFolder.appending(path: "1-ground.svg"), atomically: true, encoding: .utf8)
try petalsSVG(scale: 1, size: Geometry.canvas).write(to: layersFolder.appending(path: "2-petals.svg"), atomically: true, encoding: .utf8)
try centreSVG(scale: 1, size: Geometry.canvas).write(to: layersFolder.appending(path: "3-centre.svg"), atomically: true, encoding: .utf8)
print("wrote the three layers to \(layersFolder.path)")

// MARK: the flattened PNG set

func render(_ pixels: Int) -> Data {
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(pixels) / Geometry.canvas
    let inset = (Geometry.canvas - Geometry.bodySize) / 2
    let body = CGRect(x: inset * s, y: inset * s, width: Geometry.bodySize * s, height: Geometry.bodySize * s)
    ctx.addPath(CGPath(roundedRect: body, cornerWidth: Geometry.bodyCorner * s, cornerHeight: Geometry.bodyCorner * s, transform: nil))
    ctx.setFillColor(color(Geometry.ground))
    ctx.fillPath()
    let middle = CGPoint(x: Geometry.canvas / 2 * s, y: Geometry.canvas / 2 * s)
    let length = (Geometry.petalOuter - Geometry.petalInner) * s
    ctx.setFillColor(color(Geometry.petal))
    for index in 0..<Geometry.petals {
        ctx.saveGState()
        ctx.translateBy(x: middle.x, y: middle.y)
        // Core Graphics' y runs up: the first petal points straight up.
        ctx.rotate(by: CGFloat(index) * 2 * .pi / CGFloat(Geometry.petals))
        ctx.fillEllipse(in: CGRect(x: -Geometry.petalWidth * s / 2, y: Geometry.petalInner * s, width: Geometry.petalWidth * s, height: length))
        ctx.restoreGState()
    }
    let r = Geometry.centreRadius * s
    ctx.setFillColor(color(Geometry.centre))
    ctx.fillEllipse(in: CGRect(x: middle.x - r, y: middle.y - r, width: 2 * r, height: 2 * r))
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

try FileManager.default.createDirectory(at: iconSet, withIntermediateDirectories: true)
var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try render(points * scale).write(to: iconSet.appending(path: name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: iconSet.appending(path: "Contents.json"))
try Data(#"{"info":{"author":"xcode","version":1}}"#.utf8).write(to: iconSet.deletingLastPathComponent().appending(path: "Contents.json"))
print("wrote \(images.count) icons to \(iconSet.path)")

// MARK: the layered Icon Composer file (M21-04)

// The format is the one this Mac's Xcode 27.1 and Icon Composer 27.1 write: a folder with
// `icon.json` and an `Assets` folder of layer images (Xcode's template "Icon Composer
// Icon.xctemplate", and an Icon Composer file made on this Mac). Its 1024 canvas is the
// whole icon body: the system masks and insets it itself, so the layers are drawn here
// with the mark scaled by 1024 / 824, to stand in the body as it does in the flat set.
if let composerFile {
    let assets = composerFile.appending(path: "Assets", directoryHint: .isDirectory)
    try? FileManager.default.removeItem(at: composerFile)
    try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
    let scale = Geometry.canvas / Geometry.bodySize
    try petalsSVG(scale: scale, size: Geometry.canvas).write(to: assets.appending(path: "petals.svg"), atomically: true, encoding: .utf8)
    try centreSVG(scale: scale, size: Geometry.canvas).write(to: assets.appending(path: "centre.svg"), atomically: true, encoding: .utf8)
    func component(_ shift: UInt32) -> String { String(format: "%.5f", Double((Geometry.ground >> shift) & 0xFF) / 255) }
    let ground = "extended-srgb:\(component(16)),\(component(8)),\(component(0)),1.00000"
    // Groups are listed top first: the centre above the petals. Each is one glass layer.
    let document: [String: Any] = [
        "fill": ["solid": ground],
        "groups": [
            ["layers": [["image-name": "centre.svg", "name": "centre", "glass": true]]],
            ["layers": [["image-name": "petals.svg", "name": "petals", "glass": true]]],
        ],
        "supported-platforms": ["squares": "shared"],
    ]
    try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys])
        .write(to: composerFile.appending(path: "icon.json"))
    print("wrote \(composerFile.path)")
}
