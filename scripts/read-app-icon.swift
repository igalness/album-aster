#!/usr/bin/env swift
// M21-04: reads a built app's icon back from the bundle, to see what each Mac is given.
//
//     swift scripts/read-app-icon.swift "<Album Aster.app>" <output folder>
//
// Writes, at 16, 32, 128, 256, 512 and 1024 pixels:
// - shown-<size>.png: the icon as this Mac draws the bundle (Finder, Dock, About);
// - catalog-<size>.png: the "AppIcon" image from the bundle's asset catalog, as AppKit loads it;
// - icns-<size>.png: the images in Contents/Resources/AppIcon.icns, which Xcode generates for
//   the deployment target (macOS 15), when that file has the size.
// It prints each image's share of opaque pixels and its cyan, black and paper pixels, so a
// blank or wrong icon shows up without opening the files.
import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    print("usage: read-app-icon.swift <app> <output folder>")
    exit(2)
}
let app = URL(filePath: arguments[1], directoryHint: .isDirectory)
let out = URL(filePath: arguments[2], directoryHint: .isDirectory)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let sizes = [16, 32, 128, 256, 512, 1024]

func draw(_ image: NSImage, pixels: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    // Asked for a picture of this size, so the system draws the icon at it (an icon drawn
    // straight into a larger rectangle than its largest image comes out blank).
    var rect = NSRect(x: 0, y: 0, width: pixels, height: pixels)
    if let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
        NSGraphicsContext.current?.cgContext.draw(cgImage, in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

/// Opaque share, and the shares of pixels near the mark's three colours.
func describe(_ rep: NSBitmapImageRep) -> String {
    var opaque = 0, cyan = 0, black = 0, paper = 0
    let total = rep.pixelsWide * rep.pixelsHigh
    for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.5 else { continue }
            opaque += 1
            let r = c.redComponent, g = c.greenComponent, b = c.blueComponent
            if b > 0.55, g > 0.45, r < 0.45 { cyan += 1 }
            if r < 0.2, g < 0.2, b < 0.2 { black += 1 }
            if r > 0.85, g > 0.85, b > 0.8 { paper += 1 }
        }
    }
    func share(_ n: Int) -> String { String(format: "%.0f%%", Double(n) / Double(total) * 100) }
    return "opaque \(share(opaque)), cyan \(share(cyan)), black \(share(black)), paper \(share(paper))"
}

func write(_ rep: NSBitmapImageRep, _ name: String) throws {
    try rep.representation(using: .png, properties: [:])!.write(to: out.appending(path: name))
    print("\(name): \(describe(rep))")
}

let shown = NSWorkspace.shared.icon(forFile: app.path)
for size in sizes { try write(draw(shown, pixels: size), "shown-\(size).png") }

if let bundle = Bundle(url: app), let catalog = bundle.image(forResource: "AppIcon") {
    for size in sizes { try write(draw(catalog, pixels: size), "catalog-\(size).png") }
} else {
    print("catalog: no AppIcon image in the bundle")
}

let icns = app.appending(path: "Contents/Resources/AppIcon.icns")
if let image = NSImage(contentsOf: icns) {
    let available = Set(image.representations.map(\.pixelsWide))
    print("AppIcon.icns has \(available.sorted()) pixels wide")
    for size in sizes where available.contains(size) {
        let rep = image.representations.first { $0.pixelsWide == size }!
        let one = NSImage(size: NSSize(width: size, height: size))
        one.addRepresentation(rep)
        try write(draw(one, pixels: size), "icns-\(size).png")
    }
} else {
    print("AppIcon.icns: none")
}
