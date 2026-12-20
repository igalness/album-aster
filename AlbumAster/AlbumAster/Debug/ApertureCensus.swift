#if DEBUG
// Debug builds only.
import AsterCore
import Foundation
import GRDB

/// M32-00: `-countApertures`, beside `-countGear`, a read-only census before any 1.5.0 change.
/// It prints numbers only, to standard error, then quits: no lens or camera name, no place,
/// path or file name. The store is opened read-only before the library opens it; the Lightroom
/// catalog is copied into the app's own temporary folder by the scan's own reader (which never
/// opens the original) and the copy is removed. Nothing is written to any library or folder.
enum ApertureCensus {
    static func runIfAsked() {
        guard CommandLine.arguments.contains("-countApertures") else { return }
        var lines = ["Album Aster: apertures in the app's own store and the Lightroom catalog, read-only, numbers only"]
        let path = URL.applicationSupportDirectory.appending(path: "Album Aster/library.sqlite").path
        do {
            let store = try MediaStore.readOnly(path: path)
            lines += try storeCensus(store)
        } catch {
            lines.append("could not read the store: \(error)")
        }
        lines += catalogCensus()
        FileHandle.standardError.write(Data((lines.joined(separator: "\n") + "\n").utf8))
        exit(0)
    }

    // MARK: the store

    private struct Group {
        var phone = 0, other = 0
    }

    private static func isHandheld(_ make: String?, _ model: String?) -> Bool {
        let deviceClass = CleanUp.deviceClass(make: make, model: model)
        return deviceClass.isPhone || deviceClass == .tablet
    }

    private static func storeCensus(_ store: MediaStore) throws -> [String] {
        var lines: [String] = []
        let sources = try store.sources()
        var places: [(name: String, ids: [Int64])] = [("All sources", sources.filter { $0.kind != SampleSource.kind }.map(\.id))]
        for (index, source) in sources.enumerated() { places.append(("Source \(index + 1) (\(source.kind))", [source.id])) }
        for place in places {
            lines.append("")
            lines.append("== \(place.name)")
            let list = place.ids.map(String.init).joined(separator: ",")
            let photo = "m.media_kind = '\(MediaKind.photo.rawValue)' AND m.source_id IN (\(list.isEmpty ? "NULL" : list))"
            let rows = try store.writer.read { db in
                try Row.fetchAll(db, sql: """
                    SELECT m.make_raw AS make, m.model_raw AS model, aster_lens(m.lens) AS lens,
                           m.aperture > 0 AS has, m.aperture AS f, m.iso AS iso, COUNT(*) AS n
                    FROM media_item m WHERE \(photo)
                    GROUP BY make, model, lens, has, f, iso
                    """)
            }
            var withAperture = Group(), without = Group()
            var iso3200 = Group(), iso3200Stopped = 0
            var widerThanF1 = 0, narrowerThanF32 = 0
            var lensPhotos: [String: Int] = [:]
            var noLens: [String: Int] = [:]
            for row in rows {
                let make: String? = row["make"], model: String? = row["model"], lens: String? = row["lens"]
                let n: Int = row["n"]
                let handheld = isHandheld(make, model)
                let has: Bool = row["has"] ?? false
                if has { handheld ? (withAperture.phone += n) : (withAperture.other += n) }
                else { handheld ? (without.phone += n) : (without.other += n) }
                if let f: Double = row["f"], f > 0, !handheld {
                    if f < 1 / pow(2, 1.0 / 12) { widerThanF1 += n }
                    if f > 32 * pow(2, 1.0 / 12) { narrowerThanF32 += n }
                }
                if let iso: Int = row["iso"], iso >= 3200 {
                    handheld ? (iso3200.phone += n) : (iso3200.other += n)
                    if !handheld, has { iso3200Stopped += n }
                }
                guard !handheld else { continue }
                if let lens {
                    if !CleanUp.isDeviceLens(lens) { lensPhotos[lens, default: 0] += n }
                } else {
                    let deviceClass = CleanUp.deviceClass(make: make, model: model)
                    let kind = switch deviceClass {
                    case .compact, .superzoom, .drone, .actionCamera: "fixed lens"
                    case .dslr, .mirrorless, .rangefinder: "interchangeable lens"
                    default: "class unknown"
                    }
                    noLens[kind, default: 0] += n
                }
            }
            lines.append("photos with an aperture\tphones and tablets \(withAperture.phone)\tother \(withAperture.other)\tall \(withAperture.phone + withAperture.other)")
            lines.append("photos with no aperture\tphones and tablets \(without.phone)\tother \(without.other)\tall \(without.phone + without.other)")
            lines.append("photos not from a phone or tablet, wider than f/1 by more than a third\t\(widerThanF1)\tnarrower than f/32 by more than a third\t\(narrowerThanF32)")
            let named = lensPhotos.filter { CleanUp.maximumAperture(fromLensName: $0.key) != nil }
            let unnamed = lensPhotos.filter { CleanUp.maximumAperture(fromLensName: $0.key) == nil }
            let variable = named.filter { CleanUp.maximumAperture(fromLensName: $0.key)?.long != nil }
            lines.append("lenses not a phone's\t\(lensPhotos.count) lenses\t\(lensPhotos.values.reduce(0, +)) photos")
            lines.append("  name gives a maximum aperture\t\(named.count) lenses\t\(named.values.reduce(0, +)) photos\t(of them variable zooms: \(variable.count) lenses, \(variable.values.reduce(0, +)) photos)")
            lines.append("  name gives none\t\(unnamed.count) lenses\t\(unnamed.values.reduce(0, +)) photos")
            lines.append("photos with no lens named, not phones or tablets\tfixed-lens camera \(noLens["fixed lens"] ?? 0)\tinterchangeable-lens camera \(noLens["interchangeable lens"] ?? 0)\tcamera class unknown \(noLens["class unknown"] ?? 0)")
            lines.append("photos at ISO 3,200 or above\tphones and tablets \(iso3200.phone)\tother \(iso3200.other)\t(other, with an aperture: \(iso3200Stopped))")
        }
        return lines
    }

    // MARK: the Lightroom catalog

    /// Every key path in each image document whose last key names an aperture, a lens or a
    /// specification, and how many photos have it. Keys only, never a value. Edit settings, Adobe's
    /// tags and scores, the place and the import's file details are skipped: they hold no camera data.
    private static func catalogCensus() -> [String] {
        var lines = ["", "== Lightroom catalog"]
        guard let data = UserDefaults.standard.data(forKey: "lightroom.bookmark") else {
            return lines + ["no Lightroom library is linked"]
        }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], bookmarkDataIsStale: &stale) else {
            return lines + ["the Lightroom library's bookmark does not resolve"]
        }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        var keyCounts: [String: Int] = [:]
        var allKeys: [String: Int] = [:]
        var images = 0
        var maxAperture: [String: Int] = [:]
        let wanted = try! NSRegularExpression(pattern: "aperture|lens|spec|fnumber", options: [.caseInsensitive])
        func walk(_ value: MessagePackValue, _ path: String, into seen: inout Set<String>, depth: Int) {
            guard depth < 6, case .map(let map) = value else { return }
            for (key, child) in map where !(depth == 0 && ["develop", "autoTags", "aesthetics", "location", "importSource"].contains(key)) {
                let keyPath = path.isEmpty ? key : "\(path).\(key)"
                if depth <= 2 { seen.insert("all:" + keyPath) }
                let camera = ["xmp.exif", "xmp.aux", "xmp.exifEX", "xmp.tiff"].contains { keyPath.hasPrefix($0 + ".") }
                if camera, wanted.firstMatch(in: key, range: NSRange(key.startIndex..., in: key)) != nil { seen.insert(keyPath) }
                walk(child, keyPath, into: &seen, depth: depth + 1)
            }
        }
        do {
            let summary = try LightroomLibrary.read(url, workingDirectory: FileManager.default.temporaryDirectory) { document in
                guard document.subtype == .image else { return }
                images += 1
                var seen = Set<String>()
                walk(document.content, "", into: &seen, depth: 0)
                // Which photos hold the EXIF maximum aperture: phone or tablet or not, with a lens named or not.
                let exif = document.content["xmp"]["exif"], tiff = document.content["xmp"]["tiff"]
                if !exif["MaxApertureValue"].isNil {
                    let handheld = isHandheld(tiff["Make"].stringValue, tiff["Model"].stringValue)
                    let lensNamed = document.content["xmp"]["aux"]["Lens"].stringValue.map { !$0.isEmpty } ?? false
                    maxAperture["\(handheld ? "phone or tablet" : "other camera"), \(lensNamed ? "lens named" : "no lens named")", default: 0] += 1
                }
                for key in seen {
                    if key.hasPrefix("all:") { allKeys[String(key.dropFirst(4)), default: 0] += 1 } else { keyCounts[key, default: 0] += 1 }
                }
            }
            lines.append("images read\t\(images)\t(decode failures \(summary.decodeFailures.count))")
            lines.append("key paths naming an aperture, a lens, a specification or the f-number, with the photos that have them:")
            for (key, count) in keyCounts.sorted(by: { $0.key < $1.key }) { lines.append("  \(key)\t\(count)") }
            lines.append("photos with xmp.exif.MaxApertureValue, by camera and lens:")
            for (key, count) in maxAperture.sorted(by: { $0.key < $1.key }) { lines.append("  \(key)\t\(count)") }
            lines.append("every key under xmp.exif, xmp.exifEX, xmp.aux and xmp.tiff, with the photos that have them:")
            for (key, count) in allKeys.sorted(by: { $0.key < $1.key }) where ["xmp.exif", "xmp.aux", "xmp.exifEX", "xmp.tiff"].contains(where: { key == $0 || key.hasPrefix($0 + ".") }) { lines.append("  \(key)\t\(count)") }
        } catch {
            lines.append("could not read the catalog: \(error)")
        }
        return lines
    }
}
#endif
