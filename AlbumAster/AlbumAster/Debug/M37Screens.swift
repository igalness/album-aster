#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M37-06: a zoom's, a prime's and a phone lens's own pages, and the lens cards.
/// `-renderScreens m37`. In-memory stores only (the sample, the large invented store, invented
/// lenses), each screen with defaults of its own.
extension ScreenRenderer {
    static func m37Screens() async -> [Screen] {
        var screens: [Screen] = []
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        func page(_ name: String, _ model: StatisticsModel) {
            for (folder, size) in [("", CGSize(width: 1440, height: 900)), ("minimum-window/", ContentView.minimumSize)] {
                screens.append(Screen(name: folder + "page/" + name, size: size, view: AnyView(StatisticsView(model: model, scrolls: false)), accent: cyan))
            }
        }
        func card(_ name: String, _ model: StatisticsModel, accent: AccentColors? = nil) {
            guard let card = model.lensCard() else { return note("card/\(name): no card") }
            note("card/\(name): \(card.facts) | \(card.context) | \(card.fileName)")
            screens.append(Screen(name: "card/" + name, size: ShareCardView.size, view: AnyView(LensCardView(card: card)), accent: accent ?? cyan, scale: ShareCardView.scale))
        }
        func note(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }
        let sample = throwawayLibrary("m37-sample", sample: true)
        guard let id = sample.sample.record?.id, let large = try? MediaStore.inMemory(), (try? LargeInventedSource.addAll(to: large)) != nil,
              let kinds = try? MediaStore.inMemory(), (try? kinds.importSource(LensKinds())) != nil,
              let crowded = try? MediaStore.inMemory(), (try? crowded.importSource(CrowdedLenses())) != nil else { return screens }
        let make = storeModels("m37-sample", sample.store, sourceId: id, sourceName: sample.sample.name, isSample: true)
        let makeLarge = storeModels("m37-large", large, sourceId: nil, sourceName: "All sources")
        let makeKinds = storeModels("m37-kinds", kinds, sourceId: nil, sourceName: "All sources")
        let makeCrowded = storeModels("m37-crowded", crowded, sourceId: nil, sourceName: "All sources")

        // The three arrangements, on the sample: every date, and a short range (by month).
        for (name, lens) in [("1-zoom", "XF18-55mmF2.8-4 R LM OIS"), ("2-prime", "XF23mmF2 R WR"), ("3-phone-lens", "iPhone 13 · main")] {
            let model = await make("lenses", nil, nil)
            await model.openLensAndWait(lens)
            note("page/\(name): \(model.lensPage.map { "\($0.kind), \($0.item.photos) photos: \($0.lines.map(\.text))" } ?? "no page")")
            page(name, model)
            card(name, model)
            if let end = model.histogram.end {
                let short = await make("lenses", DateRange(first: end.advanced(by: -13), last: end.advanced(by: -2)), nil)
                await short.openLensAndWait(lens)
                page(name + "-short-range", short)
                card(name + "-short-range", short)
            }
        }
        // A phone lens's name on one line, with its dot; long ones; a prime with no known equivalent.
        for (name, lens) in [("4-phone-name-on-one-line", "iPad · main"), ("5-phone-long-name", "iPhone 16 Pro Max · ultra wide"),
                             ("6-prime-no-equivalent", LensKinds.unknownBody), ("7-prime-slash-and-colon", LensKinds.slashed),
                             ("11-phone-longest-name", "iPad Pro (12.9-inch) (4th generation) · ultra wide")] {
            let model = await makeKinds("lenses", nil, nil)
            await model.openLensAndWait(lens)
            note("page/\(name): \(model.lensPage.map { "\($0.kind): \($0.lines.map(\.text))" } ?? "no page")")
            page(name, model)
            card(name, model)
        }
        // Camera names cut in their middle, in the Cameras chart and at the head of it; the longest lens name.
        for (name, lens) in [("8-cut-camera-names", CrowdedLenses.zoom), ("9-long-name", CrowdedLenses.long)] {
            let model = await makeCrowded("lenses", nil, nil)
            await model.openLensAndWait(lens)
            page(name, model)
            card(name, model)
        }
        // On the large invented store.
        let busy = await makeLarge("lenses", nil, nil)
        let mostUsed = busy.groups["lenses"]?.first { !$0.isUnknown && !CleanUp.isDeviceLens($0.key) }?.key ?? ""
        await busy.openLensAndWait(mostUsed)
        page("10-invented-library", busy)
        card("10-invented-library", busy)
        card("10-invented-library-marigold", busy, accent: AccentColors(rgb: AccentChoice.preset(.marigold).rgb))
        return screens
    }
}

/// Invented photos with the lenses the sample has none of: a phone lens with a name short enough
/// for one line and two with long names, a prime on a camera of no known sensor size, and a
/// maker's name with a slash and a colon in it.
struct LensKinds: LibrarySource {
    static let kind = "folder"
    static let unknownBody = "AO 40mm F2.8"
    static let slashed = "SUMMILUX 1:1.7/28 ASPH."
    var displayName: String { "Lens kinds" }
    var location: String { "/invented/lens-kinds" }

    func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
        let lenses: [(lens: String, make: String, model: String, focal: Double, apertures: [Double], count: Int)] = [
            ("iPad back camera 3.3mm f/2.4", "Apple", "iPad", 3.3, [2.4], 90),
            ("iPhone 16 Pro Max back triple camera 2.22mm f/2.2", "Apple", "iPhone 16 Pro Max", 2.22, [2.2], 140),
            ("iPad Pro (12.9-inch) (4th generation) back triple camera 2.22mm f/2.2", "Apple", "iPad Pro (12.9-inch) (4th generation)", 2.22, [2.2], 60),
            (Self.unknownBody, "Aster", "Field One", 40, [2.8, 4, 5.6, 8], 220),
            (Self.slashed, "Aster", "Field Two", 28, [1.7, 2, 2.8, 4, 5.6, 11], 260),
        ]
        var number = 0
        for lens in lenses {
            for index in 0..<lens.count {
                var item = MediaItem(sourceItemId: "kinds-\(number)", kind: .photo)
                item.makeRaw = lens.make
                item.modelRaw = lens.model
                item.lens = lens.lens
                item.focalLength = lens.focal
                item.aperture = lens.apertures[index * index % lens.apertures.count]
                item.iso = 200
                item.captureDate = String(format: "%04d-%02d-14T10:00:00", 2017 + index * 5 % 8, 1 + index % 12)
                try emit(item)
                number += 1
            }
        }
        return number
    }
}
#endif
