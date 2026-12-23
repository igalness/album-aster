#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M36-05: a lens's page, and Cameras split by Stops down. `-renderScreens m36`. In-memory stores
/// only (the sample, the large invented store), each screen with defaults of its own.
extension ScreenRenderer {
    static func m36Screens() async -> [Screen] {
        var screens: [Screen] = []
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        let both = [("", CGSize(width: 1440, height: 900)), ("minimum-window/", ContentView.minimumSize)]
        func add(_ name: String, _ model: StatisticsModel, drawnBefore: Int = 0) {
            for (folder, size) in both {
                screens.append(Screen(name: folder + name, size: size, view: AnyView(StatisticsView(model: model, scrolls: false)), accent: cyan, drawnBefore: drawnBefore))
            }
        }
        func note(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }
        let sample = throwawayLibrary("m36-sample", sample: true)
        guard let id = sample.sample.record?.id, let large = try? MediaStore.inMemory(),
              (try? LargeInventedSource.addAll(to: large)) != nil else { return screens }
        let make = storeModels("m36-sample", sample.store, sourceId: id, sourceName: sample.sample.name, isSample: true)
        let makeLarge = storeModels("m36-large", large, sourceId: nil, sourceName: "All sources")

        // A lens's page, in the zoom's arrangement for every lens (M36).
        let lenses = await make("lenses", nil, nil)
        let named = lenses.groups["lenses"]?.filter { !$0.isUnknown }.map(\.key) ?? []
        let zoom = "XF18-55mmF2.8-4 R LM OIS"
        let prime = named.first { CleanUp.focalLength(fromLensName: $0) != nil && !CleanUp.isDeviceLens($0) } ?? ""
        let phone = named.first(where: CleanUp.isDeviceLens) ?? ""
        for (name, lens) in [("1-zoom", zoom), ("2-prime", prime), ("3-phone-lens", phone)] {
            let model = await make("lenses", nil, nil)
            await model.openLensAndWait(lens)
            note("page/\(name): \(lens), \(model.lensPage.map { "\($0.kind), \($0.item.photos) photos" } ?? "no page")")
            add("page/\(name)", model)
        }
        // The longest lens name the two libraries hold.
        let all = await makeLarge("lenses", nil, nil)
        let longest = (all.groups["lenses"]?.filter { !$0.isUnknown }.map(\.key) ?? []).max { $0.count < $1.count } ?? ""
        let long = longest.count > (named.map(\.count).max() ?? 0) ? all : lenses
        let name = longest.count > (named.map(\.count).max() ?? 0) ? longest : named.max { $0.count < $1.count } ?? ""
        await long.openLensAndWait(name)
        note("page/4-longest-name: \(name) (\(name.count) characters)")
        add("page/4-longest-name", long)
        // A short range, by month; and one with no photo of the lens.
        if let end = lenses.histogram.end {
            let months = await make("lenses", DateRange(first: end.advanced(by: -13), last: end.advanced(by: -2)), nil)
            await months.openLensAndWait(zoom)
            add("page/5-months", months)
        }
        // Opened with every date, then the range set to the months before the lens's first photo.
        let none = await make("lenses", nil, nil)
        await none.openLensAndWait(zoom)
        if let first = none.lensPage?.item.firstUsed, let start = none.histogram.start {
            await none.applyRange(DateRange(first: start, last: first.advanced(by: -1)))
            note("page/6-nothing-in-range: \(none.lensPage?.item.photos ?? -1) photos to \(first.advanced(by: -1).longLabel)")
            add("page/6-nothing-in-range", none)
        }
        // On the large invented store.
        let busy = await makeLarge("lenses", nil, nil)
        let mostUsed = busy.groups["lenses"]?.first { !$0.isUnknown && !CleanUp.isDeviceLens($0.key) }?.key ?? ""
        await busy.openLensAndWait(mostUsed)
        note("page/7-invented-library: \(mostUsed)")
        add("page/7-invented-library", busy)

        // The most a page can hold: a lens on seven cameras with long names, at every focal length.
        if let store = try? MediaStore.inMemory(), (try? store.importSource(CrowdedLenses())) != nil {
            let crowded = storeModels("m36-crowded", store, sourceId: nil, sourceName: "All sources")
            for (name, lens) in [("8-crowded", CrowdedLenses.zoom), ("9-long-name", CrowdedLenses.long)] {
                let model = await crowded("lenses", nil, nil)
                await model.openLensAndWait(lens)
                add("page/\(name)", model)
            }
        }

        // The list before a page is opened and after Back: Smaller items open, split by Stops down.
        func list() async -> StatisticsModel {
            let model = await makeLarge("lenses", nil, nil)
            model.setSmallerOpen(true, for: model.selected)
            await model.applySplit(Split(id: "stopsDownSplit"), for: model.selected)
            return model
        }
        // M37-00d: the first two drawings of a list in a run differ from every later one by one level
        // in a few pixels, with a page opened between or not: both are kept from the fourth on.
        add("back/1-before", await list(), drawnBefore: 3)
        let back = await list()
        await back.openLensAndWait(mostUsed)
        note("back: on a page \(back.lensPage != nil)")
        back.closeLensPage()
        add("back/2-after", back, drawnBefore: 3)

        // M36-02: Cameras split by Stops down, and its share card.
        for (folder, model) in [("sample", await make("cameras", nil, nil)), ("invented", await makeLarge("cameras", nil, nil))] {
            await model.applySplit(Split(id: "stopsDownSplit"), for: model.selected)
            add("cameras-by-stops-down/\(folder)", model)
            if let card = ShareCardView(model: model, accent: cyan) {
                screens.append(Screen(name: "cameras-by-stops-down/\(folder)-card", size: ShareCardView.size, view: AnyView(card),
                                      accent: cyan, scale: ShareCardView.scale))
            }
        }
        return screens
    }
}

/// Invented lenses that ask the most of a lens's page: one on seven cameras with long names, at
/// every focal length from 18 to 300 mm and every aperture, over 24 years; one with a name of 127
/// characters; one with no value for anything but its name.
struct CrowdedLenses: LibrarySource {
    static let kind = "folder"
    static let zoom = "AO 18-300mm F2.8-6.3 Di III-A VC VXD"
    static let long = "AO Aster Optical Anastigmat Super Wide Angle Tilt Shift Macro 100-400mm F4.5-5.6 GM OSS II Limited Anniversary Edition Mark Three"
    static let bare = "AO Nothing Known"
    /// Photos more with the zoom, for a second scan of the same source.
    var more = 0
    var displayName: String { "Crowded lenses" }
    var location: String { "/invented/crowded" }

    func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
        let models = ["ASTER ONE HUNDRED MEGAPIXEL MARK IV", "ASTER POCKET ZOOM TRAVELLER SX", "A-1", "A-2", "ASTER FIELD CAMERA NUMBER NINE", "A-3", "A-4"]
        let apertures = [2.8, 3.2, 3.5, 4, 4.5, 5, 5.6, 6.3, 7.1, 8, 9, 10, 11, 13, 14, 16, 18, 20, 22, 25, 29, 32]
        var number = 0
        func photo(_ lens: String, focal: Double?, aperture: Double?, model: String?, date: String?) throws {
            var item = MediaItem(sourceItemId: "crowded-\(number)", kind: .photo)
            item.makeRaw = model == nil ? nil : "ASTER"
            item.modelRaw = model
            item.lens = lens
            item.focalLength = focal
            item.aperture = aperture
            item.iso = number.isMultiple(of: 3) ? 6400 : 200
            item.captureDate = date
            try emit(item)
            number += 1
        }
        for index in 0..<more { try photo(Self.zoom, focal: 50, aperture: 8, model: "A-1", date: "2014-0\(1 + index % 9)-12T10:00:00") }
        for index in 0..<9_000 {
            // Many at the ends of the zoom, the rest at any length between.
            let focal = index.isMultiple(of: 4) ? 18 : index.isMultiple(of: 5) ? 300 : Double(18 + index * 37 % 283)
            try photo(Self.zoom, focal: focal, aperture: apertures[index * 7 % apertures.count], model: models[min(index % 11, 6)],
                      date: String(format: "%04d-%02d-11T10:00:00", 2002 + index % 24, 1 + index % 12))
        }
        for index in 0..<40 {
            try photo(Self.long, focal: 100 + Double(index % 7) * 50, aperture: apertures[4 + index % 8], model: models[index % 2],
                      date: "2024-0\(1 + index % 9)-11T10:00:00")
        }
        for _ in 0..<3 { try photo(Self.bare, focal: nil, aperture: nil, model: nil, date: nil) }
        return number
    }
}
#endif
