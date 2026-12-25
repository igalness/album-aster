#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M38b-01: a lens's name on its page, on one line first. `-renderScreens m38b`. Each page at the
/// minimum window, at 1280 × 820 and at 1440 × 900, from in-memory stores only (the sample, the
/// large invented store, invented lenses).
extension ScreenRenderer {
    static func m38bScreens() async -> [Screen] {
        var screens: [Screen] = []
        func note(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }
        let sample = throwawayLibrary("m38b-sample", sample: true)
        guard let id = sample.sample.record?.id, let large = try? MediaStore.inMemory(), (try? LargeInventedSource.addAll(to: large)) != nil,
              let kinds = try? MediaStore.inMemory(), (try? kinds.importSource(LensKinds())) != nil,
              let named = try? MediaStore.inMemory(), (try? named.importSource(NamedLenses(zooms: true))) != nil else { return screens }
        let make = storeModels("m38b-sample", sample.store, sourceId: id, sourceName: sample.sample.name, isSample: true)
        let makeLarge = storeModels("m38b-large", large, sourceId: nil, sourceName: "All sources")
        let makeKinds = storeModels("m38b-kinds", kinds, sourceId: nil, sourceName: "All sources")
        let makeNamed = storeModels("m38b-named", named, sourceId: nil, sourceName: "All sources")
        func longest(_ model: StatisticsModel) -> String {
            (model.groups["lenses"] ?? []).filter { !$0.isUnknown }.map(\.key).max { $0.count < $1.count } ?? ""
        }
        for (name, make, lens) in [
            ("1-zoom", make, "XF18-55mmF2.8-4 R LM OIS"), ("2-prime", make, "XF23mmF2 R WR"), ("3-phone-lens", make, "iPhone 13 · main"),
            ("4-longest-name-sample", make, longest(await make("lenses", nil, nil))),
            ("5-longest-name-large-store", makeLarge, longest(await makeLarge("lenses", nil, nil))),
            ("6-name-on-two-lines", makeNamed, NamedLenses.twoLines),
            ("7-ipad-long-name", makeKinds, "iPad Pro (12.9-inch) (4th generation) · ultra wide"),
        ] {
            let model = await make("lenses", nil, nil)
            await model.openLensAndWait(lens)
            note("\(name): \(lens), \(model.lensPage.map { "\($0.kind)" } ?? "no page")")
            for (folder, size) in [("minimum-window", ContentView.minimumSize), ("1280x820", ContentView.defaultSize), ("1440x900", CGSize(width: 1440, height: 900))] {
                screens.append(Screen(name: "\(folder)/\(name)", size: size, view: AnyView(StatisticsView(model: model, scrolls: false)),
                                      accent: AccentColors(rgb: AccentChoice.default.rgb)))
            }
        }
        return screens
    }
}

/// Invented lenses whose names say no focal length, one for each size a name can take: with one
/// focal length they are primes, with three zooms, under the same names.
struct NamedLenses: LibrarySource {
    static let kind = "folder"
    static let twoLines = "AO Aster Wide Field Mark II"
    /// The size at which each fits on one line with room above and below; `nil` for two lines.
    static let oneLine: [String: CGFloat?] = [
        "AO Portrait": 76, "AO Soft Portrait": 64, "AO Aster Portrait": 56, "AO Aster Portrait II": 48, "AO Aster Portrait Mark II": 40, twoLines: nil,
    ]
    let zooms: Bool
    var displayName: String { "Named lenses" }
    var location: String { "/invented/named-lenses" }

    func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
        var number = 0
        for lens in Self.oneLine.keys.sorted() {
            for index in 0..<120 {
                var item = MediaItem(sourceItemId: "named-\(number)", kind: .photo)
                item.makeRaw = "Aster"
                item.modelRaw = "Field Two"
                item.lens = lens
                item.focalLength = zooms ? [35, 50, 85][index % 3] : 50
                item.aperture = [2, 2.8, 4, 8][index * index % 4]
                item.iso = index.isMultiple(of: 5) ? 6400 : 200
                item.captureDate = String(format: "%04d-%02d-14T10:00:00", 2018 + index % 7, 1 + index % 12)
                try emit(item)
                number += 1
            }
        }
        return number
    }
}
#endif
