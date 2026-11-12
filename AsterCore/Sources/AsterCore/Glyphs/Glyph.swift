import Foundation

/// The app's own line glyphs, as SVG path data. Device and lens glyphs are
/// copied from `design/icons.json`; the source, folder and interface glyphs
/// from the approved boards in `design/boards/`. All are stroke-only with
/// round caps and joins. The app draws them with `SVGPath`.
public enum Glyph: String, Sendable, CaseIterable {
    // Cameras (icons.json "cameras")
    case dslr, mirrorless, rangefinder, compact, superzoom
    case phoneModern, phoneHomeButton, phoneClassic, drone, actionCamera, unknown
    // Lenses (icons.json "lenses")
    case prime, zoom, telephoto, wide, phoneLens
    // Sources and interface (boards)
    case lightroom, applePhotos, folder, add, crosshair, lock, more
    // All sources (M4-03): three stacked frames, in the icons.json style
    case allSources

    /// Width and height of the square the path is drawn in.
    public var viewBox: Double {
        switch self {
        case .add, .crosshair: 44
        default: 24
        }
    }

    public var pathData: String {
        switch self {
        case .dslr: "M3 8h4l1.5-3h7L17 8h4v11H3zM8.5 13.5a3.5 3.5 0 1 0 7 0a3.5 3.5 0 1 0-7 0"
        case .mirrorless: "M3 8h6l1-2h4l1 2h6v10H3zM8.8 13a3.2 3.2 0 1 0 6.4 0a3.2 3.2 0 1 0-6.4 0M5.5 8V6.5h2V8"
        case .rangefinder: "M4.5 7h15a1.5 1.5 0 0 1 1.5 1.5v8a1.5 1.5 0 0 1-1.5 1.5h-15A1.5 1.5 0 0 1 3 16.5v-8A1.5 1.5 0 0 1 4.5 7zM9.8 12.5a3.2 3.2 0 1 0 6.4 0a3.2 3.2 0 1 0-6.4 0M5 9h2.5v1.6H5z"
        case .compact: "M5 8h14a2 2 0 0 1 2 2v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-6a2 2 0 0 1 2-2zM9.6 13a2.4 2.4 0 1 0 4.8 0a2.4 2.4 0 1 0-4.8 0M16.5 10.5H18"
        case .superzoom: "M2.5 9h5L9 6h6l1.5 3h5v10h-19zM7.7 14a4.3 4.3 0 1 0 8.6 0a4.3 4.3 0 1 0-8.6 0M10 14a2 2 0 1 0 4 0a2 2 0 1 0-4 0"
        case .phoneModern: "M8.5 2.5h7a2 2 0 0 1 2 2v15a2 2 0 0 1-2 2h-7a2 2 0 0 1-2-2v-15a2 2 0 0 1 2-2zM10.5 5h3"
        case .phoneHomeButton: "M8.5 2.5h7a2 2 0 0 1 2 2v15a2 2 0 0 1-2 2h-7a2 2 0 0 1-2-2v-15a2 2 0 0 1 2-2zM11 18.5a1 1 0 1 0 2 0a1 1 0 1 0-2 0M6.5 6h11M6.5 16h11"
        case .phoneClassic: "M9 2.5h6a2 2 0 0 1 2 2v15a2 2 0 0 1-2 2H9a2 2 0 0 1-2-2v-15a2 2 0 0 1 2-2zM9.5 5.5h5v5h-5zM9.8 13.5h.4M11.8 13.5h.4M13.8 13.5h.4M9.8 16h.4M11.8 16h.4M13.8 16h.4M9.8 18.5h.4M11.8 18.5h.4M13.8 18.5h.4"
        case .drone: "M2.5 6a2.5 2.5 0 1 0 5 0a2.5 2.5 0 1 0-5 0M16.5 6a2.5 2.5 0 1 0 5 0a2.5 2.5 0 1 0-5 0M2.5 18a2.5 2.5 0 1 0 5 0a2.5 2.5 0 1 0-5 0M16.5 18a2.5 2.5 0 1 0 5 0a2.5 2.5 0 1 0-5 0M7 8l3 2.5M17 8l-3 2.5M7 16l3-2.5M17 16l-3-2.5M10 10h4v4h-4z"
        case .actionCamera: "M6.5 5h11A2.5 2.5 0 0 1 20 7.5v9a2.5 2.5 0 0 1-2.5 2.5h-11A2.5 2.5 0 0 1 4 16.5v-9A2.5 2.5 0 0 1 6.5 5zM12.4 10a2.6 2.6 0 1 0 5.2 0a2.6 2.6 0 1 0-5.2 0M7 15h4"
        case .unknown: "M5 8h14a2 2 0 0 1 2 2v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-6a2 2 0 0 1 2-2zM10.5 11.5a1.5 1.5 0 1 1 2.4 1.2c-.6.4-.9.8-.9 1.3M12 16h.01"
        case .prime: "M8 6h8v12H8zM6 8v8M8 10h8"
        case .zoom: "M6 7h12v10H6zM4 9v6M10 7v10M14 7v10"
        case .telephoto: "M3 9.5h4l3-2.5h11v10H10l-3-2.5H3zM14 7v10M18 7v10"
        case .wide: "M9 7h7v10H9zM16 7c3 1.5 3 8.5 0 10M7 9v6M9 9H7M9 15H7"
        case .phoneLens: "M9 5h6a4 4 0 0 1 4 4v6a4 4 0 0 1-4 4H9a4 4 0 0 1-4-4V9a4 4 0 0 1 4-4zM8.5 12a3.5 3.5 0 1 0 7 0a3.5 3.5 0 1 0-7 0M10.8 12a1.2 1.2 0 1 0 2.4 0a1.2 1.2 0 1 0-2.4 0"
        // Main.dc.html: Lightroom tile, Apple Photos tile, folder tile.
        case .lightroom: "M3 5h18v14H3zM3 16l5-5 4 4 3-3 6 6M15.5 9.5h.01"
        case .applePhotos: "M8.8 12a3.2 3.2 0 1 0 6.4 0a3.2 3.2 0 1 0-6.4 0M12 2.5v4M12 17.5v4M2.5 12h4M17.5 12h4M5.3 5.3l2.8 2.8M15.9 15.9l2.8 2.8M5.3 18.7l2.8-2.8M15.9 8.1l2.8-2.8"
        case .folder: "M2.5 6h7l2 2.5h10V19h-19z"
        // Main.dc.html: Add folder tile, headline mark, privacy lock.
        case .add: "M22 4v36M4 22h36"
        case .crosshair: "M22 2v40M2 22h40"
        case .lock: "M5 11h14v9H5zM8 11V8a4 4 0 0 1 8 0v3"
        // StatsPie.dc.html: the "smaller items" row.
        case .more: "M6 12h.01M12 12h.01M18 12h.01"
        // Drawn for M4-03: a front frame with two more stacked behind it.
        case .allSources: "M3 9h12v12H3zM6 9V6h12v12h-3M9 6V3h12v12h-3M5.5 18l3-3.5 2.5 2.5 2-2 1.5 1.5"
        }
    }

    /// The glyph for a class of device.
    public static func forDevice(_ deviceClass: DeviceClass) -> Glyph {
        switch deviceClass {
        case .dslr: .dslr
        case .mirrorless: .mirrorless
        case .rangefinder: .rangefinder
        case .compact: .compact
        case .superzoom: .superzoom
        case .phoneModern, .tablet: .phoneModern
        case .phoneHomeButton: .phoneHomeButton
        case .phoneClassic: .phoneClassic
        case .drone: .drone
        case .actionCamera: .actionCamera
        case .unknown: .unknown
        }
    }

    /// iPhones and iPads are drawn with Apple's system symbols instead.
    public static func systemSymbol(for deviceClass: DeviceClass, brand: String?) -> String? {
        guard brand == "Apple" else { return nil }
        switch deviceClass {
        case .phoneModern: return "iphone"
        case .phoneHomeButton: return "iphone.homebutton"
        case .tablet: return "ipad"
        default: return nil
        }
    }

    /// Prime lenses at or below this focal length are wide; lenses reaching
    /// this far or further are telephoto.
    static let wideUpToMillimetres = 20.0
    static let telephotoFromMillimetres = 135.0

    /// The glyph for a lens, read from its name: a range ("24-70mm") is a zoom
    /// or telephoto, a single focal length a prime, wide or telephoto.
    public static func forLens(_ lens: String?, isPhone: Bool) -> Glyph? {
        guard let lens = CleanUp.nonBlank(lens) else { return nil }
        if isPhone { return .phoneLens }
        if let range = lens.range(of: #"(\d+(\.\d+)?)-(\d+(\.\d+)?) ?mm"#, options: [.regularExpression, .caseInsensitive]) {
            let numbers = lens[range].split(separator: "-").compactMap { Double($0.filter { $0.isNumber || $0 == "." }) }
            return (numbers.last ?? 0) >= telephotoFromMillimetres ? .telephoto : .zoom
        }
        if let focal = CleanUp.lensMillimetres(lens) {
            if focal <= wideUpToMillimetres { return .wide }
            if focal >= telephotoFromMillimetres { return .telephoto }
        }
        return .prime
    }
}
