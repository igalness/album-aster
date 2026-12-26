#if DEBUG
// Debug builds only.
import AsterCore
import Foundation

/// Counts in the app's own store, read-only, printed before anything opens it.
extension AppDelegate {
    /// M23-01: `-countPhoneLenses` (beside `-timeLargeStore` and its relatives) opens the
    /// app's own store read-only, prints to standard error, for every camera whose clean
    /// name starts with "iPhone 13", each stored lens name and focal length, the phone
    /// camera `CleanUp.phoneCamera(make:model:lens:focalLength:)` gives it, the lens name
    /// Cameras by Lens shows, and the number of photos, then quits. Counts and lens names
    /// only: no file name, path, date or place. It reads the store, never a photo library,
    /// and runs before the library opens the store, so nothing at all is written.
    static func countPhoneLensesIfAsked() {
        guard CommandLine.arguments.contains("-countPhoneLenses") else { return }
        let path = URL.applicationSupportDirectory.appending(path: "Album Aster/library.sqlite").path
        var lines = ["Album Aster: iPhone 13 lenses in the app's own store, read-only",
                     "camera\tlens name\tfocal length\tphone camera\tCameras by Lens\tphotos"]
        do {
            let store = try MediaStore.readOnly(path: path)
            for row in try store.phoneLensCensus(cameraPrefix: "iPhone 13") {
                lines.append([row.camera, row.lens ?? "(none)", row.focalLength.map { "\($0) mm" } ?? "(none)",
                              row.phoneCamera?.displayName ?? "(none)", row.lensLabel ?? "(none)", String(row.photos)]
                    .joined(separator: "\t"))
            }
        } catch {
            lines.append("could not read the store: \(error)")
        }
        FileHandle.standardError.write(Data((lines.joined(separator: "\n") + "\n").utf8))
        exit(0)
    }

    /// M28-00: `-countGear`, beside `-countPhoneLenses`, opens the app's own store read-only and
    /// prints to standard error, for All sources and for each source: how many cameras and lenses
    /// My gear would list (a phone's or tablet's own lenses left out), how many of the cameras are
    /// phones or tablets, and for each of the eight statistics how many items its list folds into
    /// "Smaller items" and how many photos they hold, at all time, as 1.3.0 folds it (with the
    /// statistic's default kind; and as Pie and as Bars where the two fold differently). Numbers
    /// only: no camera or lens name, no file name, path, date or place. Then quits. It reads the
    /// store, never a photo library, and runs before the library opens the store.
    static func countGearIfAsked() {
        guard CommandLine.arguments.contains("-countGear") else { return }
        let path = URL.applicationSupportDirectory.appending(path: "Album Aster/library.sqlite").path
        var lines = ["Album Aster: My gear and Smaller items in the app's own store, read-only, numbers only"]
        do {
            let store = try MediaStore.readOnly(path: path)
            let statistics = Statistics(store: store)
            let sources = try store.sources()
            let real = sources.filter { $0.kind != SampleSource.kind }
            var places: [(name: String, filters: FilterSet)] = [("All sources", FilterSet(sourceIds: Set(real.map(\.id))))]
            for (index, source) in sources.enumerated() {
                places.append(("Source \(index + 1) (\(source.kind))", FilterSet(sourceIds: [source.id])))
            }
            for place in places {
                lines.append("")
                lines.append("== \(place.name)")
                let cameras = try statistics.groupedCounts(.camera, filters: place.filters).filter { !$0.isUnknown }
                let lenses = try statistics.groupedCounts(.lensName, filters: place.filters).filter { !$0.isUnknown }
                let isDeviceLens = CleanUp.isDeviceLens
                let phones = cameras.filter { let c = CleanUp.deviceClass(cameraKey: $0.key); return c.isPhone || c == .tablet }
                lines.append("cameras\t\(cameras.count)\t(phones or tablets \(phones.count))")
                lines.append("lenses\t\(lenses.filter { !isDeviceLens($0.key) }.count)\t(phone or tablet lenses left out \(lenses.filter { isDeviceLens($0.key) }.count))")
                lines.append("statistic\tkind\tfolded items\tphotos")
                for statistic in Statistic.standard {
                    let groups = try statistics.groupedCounts(statistic.dimension(lens: nil), measure: statistic.measure, filters: place.filters)
                    let known = groups.filter { !$0.isUnknown }
                    let kinds = statistic.dimension.ordering == .countDescending ? statistic.charts.filter { $0 != .overTime } : [statistic.defaultChart]
                    for kind in kinds {
                        let summary = StatisticSummary(groups: groups, statistic: statistic, chart: kind)
                        let pinned: Set<String> = [SummaryRow.earlierKey, SummaryRow.shorterKey, SummaryRow.longerKey]
                        let listed = summary.listRows.filter { !$0.isOther && !pinned.contains($0.key) }.count
                        // Every item that could be a row of its own: an axis tail ("Earlier", "Shorter",
                        // "Longer") holds its own, and a year filled in on the axis holds none.
                        let items = statistic.dimension.ordering == .countDescending ? known.count
                            : StatisticSummary(groups: groups, statistic: statistic, chart: .bar).chartRows
                                .filter { $0.value > 0 && !pinned.contains($0.key) }.count
                        let folded = summary.listRows.first(where: \.isOther).map { (items: items - listed, photos: $0.value) } ?? (items: 0, photos: 0)
                        lines.append("\(statistic.title)\t\(kind.rawValue)\t\(folded.items)\t\(folded.photos)")
                    }
                }
            }
        } catch {
            lines.append("could not read the store: \(error)")
        }
        FileHandle.standardError.write(Data((lines.joined(separator: "\n") + "\n").utf8))
        exit(0)
    }
}
#endif
