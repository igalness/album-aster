#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M38-01: the 1.6.0 store screenshots at 2880 × 1800 in the default Cyan. `-renderScreens m38`.
/// `store/listing/` holds the App Store listing's ten and nothing else, named in the listing's
/// order; `store/extra/` the rest of 1.5.0's twenty under their names, and 1.6.0's others with the
/// lens cards (2400 × 1800). In-memory stores only, each screen with defaults of its own.
extension ScreenRenderer {
    /// 1.5.0's screens in the listing, by their names there. The two lens pages are 1.6.0's own.
    private static let listed = [
        "17-stops-down": "02-stops-down", "16-apertures": "03-apertures", "10-lenses-over-time": "04-lenses-over-time",
        "14-my-gear": "06-my-gear", "19-lenses-by-stops-down": "07-lenses-by-stops-down", "8-years-by-camera": "08-years-by-camera",
        "6-cameras-date-range": "09-cameras-date-range", "2-focalLengths": "10-focal-lengths",
    ]

    static func m38Screens() async -> [Screen] {
        let cyan = AccentColors(rgb: AccentChoice.default.rgb)
        var screens = await store150Screens().map { screen in
            let name = String(screen.name.dropFirst("store/".count))
            return Screen(name: listed[name].map { "store/listing/" + $0 } ?? "store/extra/" + name, size: screen.size, view: screen.view,
                          accent: screen.accent, scale: screen.scale)
        }
        func add(_ name: String, _ model: StatisticsModel) {
            screens.append(Screen(name: "store/" + name, size: CGSize(width: 1440, height: 900), view: AnyView(StatisticsView(model: model, scrolls: false)), accent: cyan))
        }
        func note(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }
        let sample = throwawayLibrary("store160", sample: true)
        guard let id = sample.sample.record?.id else { return screens }
        let make = storeModels("store160", sample.store, sourceId: id, sourceName: sample.sample.name, isSample: true)

        for (page, card, lens) in [("listing/01-lens-page-zoom", "extra/23-lens-card-zoom", "XF18-55mmF2.8-4 R LM OIS"),
                                   ("listing/05-lens-page-prime", "extra/24-lens-card-prime", "XF23mmF2 R WR"),
                                   ("extra/22-lens-page-phone", nil, "iPhone 13 · main")] as [(String, String?, String)] {
            let model = await make("lenses", nil, nil)
            await model.openLensAndWait(lens)
            note("store/\(page): \(model.lensPage.map { "\($0.kind), \($0.item.photos) photos: \($0.lines.map(\.text))" } ?? "no page")")
            add(page, model)
            if let card, let drawn = model.lensCard() {
                screens.append(Screen(name: "store/" + card, size: ShareCardView.size, view: AnyView(LensCardView(card: drawn)), accent: cyan, scale: ShareCardView.scale))
            }
        }
        let cameras = await make("cameras", nil, nil)
        await cameras.applySplit(Split(id: "stopsDownSplit"), for: cameras.selected)
        add("extra/21-cameras-by-stops-down", cameras)
        return screens
    }
}
#endif
