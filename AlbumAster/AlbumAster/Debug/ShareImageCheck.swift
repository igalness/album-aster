#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import ImageIO

/// M16-04: the share image's checks without the window (`-isolated -checkShareImage`),
/// for when UI tests cannot run, and for what a UI test cannot see. Returns the failures.
@MainActor
enum ShareImageCheck {
    static func run(library: Library) async -> [String] {
        var failures: [String] = []
        func check(_ ok: Bool, _ what: String) {
            FileHandle.standardError.write(Data("  \(ok ? "ok  " : "FAIL") \(what)\n".utf8))
            if !ok { failures.append(what) }
        }
        library.addSample()
        library.addInventedFolder(named: "Invented trips")
        await library.waitForScans()
        let accent = AccentColors(rgb: AccentChoice.default.rgb)
        let defaults = LaunchEnvironment.defaults
        guard let sampleId = library.sample.record?.id, let folder = library.folders.first, let folderId = folder.record?.id else {
            check(false, "the sample and the folder are scanned")
            return failures
        }
        func model(_ id: Int64, _ name: String, sample: Bool, _ statistic: Statistic, range: DateRange?) async -> StatisticsModel {
            let model = StatisticsModel(store: library.store, sourceId: id, sourceName: name, isSample: sample,
                                        selected: statistic, defaults: defaults)
            await model.load()
            await model.applyRange(range)
            return model
        }
        // The card's numbers are the screen's: every statistic, all time and two ranges (one short enough for months).
        let ranges: [DateRange?] = [nil, DateRange(first: Month(key: "2019-03")!, last: Month(key: "2021-08")!),
                                    DateRange(first: Month(key: "2022-01")!, last: Month(key: "2023-06")!)]
        var compared = 0
        for range in ranges {
            for statistic in Statistic.standard {
                let shown = await model(sampleId, "Sample", sample: true, statistic, range: range)
                let what = "\(statistic.id) \(range.map { "\($0.first!.key)…\($0.last!.key)" } ?? "all time")"
                guard let summary = shown.summary(for: statistic) else {
                    check(false, "\(what): counted")
                    continue
                }
                // Nothing to draw (no phone photos in that range): no card, and that is right.
                guard let card = shown.shareCard() else {
                    if summary.total == 0 { compared += 1 } else { check(false, "\(what): a card") }
                    continue
                }
                var same = card.total == summary.total && card.chartRows == summary.chartRows
                    && card.headline == shown.shown(statistic).headline
                if statistic.fillsYearGaps {
                    // A timeline lists its six largest, with no "Smaller items" (M17-00).
                    same = same && card.rows.allSatisfy { !$0.isOther && summary.listRows.contains($0) }
                        && card.rows.map(\.value) == card.rows.map(\.value).sorted(by: >)
                } else {
                    same = same && card.rows.reduce(0) { $0 + $1.value } == summary.total
                    // M33-00d: Apertures' card lists whole stops, and Stops down's (M33-03); their rows
                    // still add up to the total.
                    let wholeStops = ["apertures", "stopsDown"].contains(statistic.id)
                    for (index, row) in card.rows.enumerated() where !row.isOther && !wholeStops { same = same && row == summary.listRows[index] }
                }
                // M19-02: Years and Years by month take the tall panel, every other card the standard layout;
                // M32-05: Apertures the tall panel too; M33-03: and Stops down.
                same = same && card.layout == (["years", "apertures", "stopsDown"].contains(statistic.id) ? .tallPanel : .standard)
                // The count is the chart's total, what the shares are of (M17-00).
                same = same && card.context.hasPrefix("Sample library · \(summary.total.formatted()) photos")
                if !same { check(false, "\(what): the card's numbers are the screen's (\(card.context))") }
                compared += 1
            }
        }
        check(compared == 3 * Statistic.standard.count,
              "the card's numbers are the screen's for \(Statistic.standard.count) statistics × 3 ranges (\(compared) compared)")
        // M19-02: the sheet's image (its preview, Copy, Share and drag-out all hand out these
        // bytes) is the card in its own layout: Years by month in the tall panel, Cameras standard.
        for (id, range, layout) in [("years", ranges[2], ShareCard.Layout.tallPanel), ("years", nil, .tallPanel), ("cameras", nil, .standard)] {
            let shown = await model(sampleId, "Sample", sample: true, Statistic.standard.first { $0.id == id }!, range: range)
            let sheet = ShareImage.make(model: shown, accent: accent)?.png
            let expected = ShareCardView(model: shown, accent: accent, layoutOverride: layout)?.png(accent: accent)
            let other = ShareCardView(model: shown, accent: accent, layoutOverride: layout == .tallPanel ? .standard : .tallPanel)?.png(accent: accent)
            check(sheet != nil && sheet == expected && sheet != other, "the share image of \(shown.shown(shown.selected).headline) is drawn in \(layout)")
        }
        ShareImage.cleanUp()
        // A folder can be called anything: its card never names it or its path.
        var named: [String] = []
        for statistic in Statistic.standard {
            let shown = await model(folderId, folder.name, sample: false, statistic, range: nil)
            for text in shown.shareCard()?.texts ?? [] where text.contains("Invented trips") || text.contains("/") {
                named.append("\(statistic.id): \(text)")
            }
        }
        check(named.isEmpty, "no card of the folder names it or a path \(named)")
        // Nothing to draw: no card, and the button is disabled.
        let phones = Statistic.standard.first { $0.id == "phoneCameras" }!
        let empty = await model(sampleId, "Sample", sample: true, phones,
                                range: DateRange(first: Month(key: "2016-01")!, last: Month(key: "2016-12")!))
        check(!empty.canShare && empty.shareCard() == nil, "an empty statistic has no share image")
        // M20-06: split cards. Every allowed pair, all time and a range: the context line names the
        // split, the card draws the screen's split, its segments add up to their bars and the bars to
        // the count in the context line; Years keeps the tall panel; the folder's split cards name nothing.
        var splitCards = 0
        for range in ranges.prefix(2) {
            for statistic in Statistic.standard {
                for split in statistic.splits {
                    let what = "\(statistic.id) by \(split.id) \(range == nil ? "all time" : "range")"
                    let shown = await model(sampleId, "Sample", sample: true, statistic, range: range)
                    await shown.applySplit(split, for: statistic)
                    defer { shown.setSplit(nil, for: statistic) }
                    guard let card = shown.shareCard() else { continue }
                    guard let view = ShareCardView(model: shown, accent: accent), let drawn = view.split else {
                        check(false, "\(what): the card draws the split")
                        continue
                    }
                    var same = card.context.hasSuffix(" · Split by \(split.name)")
                        && card.context.contains("\(card.total.formatted()) photos")
                        && card.chartRows.reduce(0) { $0 + $1.value } == card.total
                        && card.chartRows.allSatisfy { drawn.segments(for: $0).reduce(0) { $0 + $1.value } == $0.value }
                        && drawn == shown.splitSummary(for: statistic)
                        && card.layout == (statistic.id == "years" ? .tallPanel : .standard)
                    for row in card.rows {
                        let keys = row.isOther && !card.foldedKeys.isEmpty ? card.foldedKeys : [row.key]
                        same = same && drawn.listSegments(combining: keys).reduce(0) { $0 + $1.value } == row.value
                    }
                    if !same { check(false, "\(what): the split card's numbers agree (\(card.context))") }
                    splitCards += 1
                }
            }
        }
        check(splitCards >= 40, "every split card's numbers agree with the screen and each other (\(splitCards) cards)")
        let splitYears = await model(sampleId, "Sample", sample: true, Statistic.standard.first { $0.id == "years" }!, range: ranges[2])
        await splitYears.applySplit(Split(id: "camera"), for: splitYears.selected)
        let splitSheet = ShareImage.make(model: splitYears, accent: accent)?.png
        check(splitSheet.map(pixelSize) == CGSize(width: 2400, height: 1800)
              && splitSheet == ShareCardView(model: splitYears, accent: accent, layoutOverride: .tallPanel)?.png(accent: accent),
              "a split Month card is a 2400 × 1800 PNG in the tall panel")
        splitYears.setSplit(nil, for: splitYears.selected)
        ShareImage.cleanUp()
        var splitNamed: [String] = []
        for statistic in Statistic.standard {
            for split in statistic.splits {
                let shown = await model(folderId, folder.name, sample: false, statistic, range: nil)
                await shown.applySplit(split, for: statistic)
                for text in shown.shareCard()?.texts ?? [] where text.contains("Invented trips") || text.contains("/") {
                    splitNamed.append("\(statistic.id) by \(split.id): \(text)")
                }
                shown.setSplit(nil, for: statistic)
            }
        }
        check(splitNamed.isEmpty, "no split card of the folder names it or a path \(splitNamed)")
        // M24-04: Over time cards. Every statistic with Over time, all time and two ranges (one by
        // month): the tall panel, "Over time" in the context line, the screen's grid, and each row's
        // cells and undated photos adding up to its count, the card's own "Smaller items" too.
        var overTimeCards = 0
        for range in ranges {
            for statistic in Statistic.standard where statistic.hasOverTime {
                let what = "\(statistic.id) over time \(range.map { "\($0.first!.key)…\($0.last!.key)" } ?? "all time")"
                defaults.set(ChartStyle.overTime.rawValue, forKey: "chartStyle.\(statistic.id)")
                defer { defaults.removeObject(forKey: "chartStyle.\(statistic.id)") }
                let shown = await model(sampleId, "Sample", sample: true, statistic, range: range)
                await shown.countOverTimeIfNeeded()
                guard let card = shown.shareCard() else { continue }
                guard let view = ShareCardView(model: shown, accent: accent), let grid = view.overTime else {
                    check(false, "\(what): the card draws the grid")
                    continue
                }
                var same = card.layout == .tallPanel && card.context.hasSuffix(" · Over time")
                    && card.context.contains("\(card.total.formatted()) photos")
                    && grid == shown.overTimeSummary(for: statistic)
                    && card.chartRows == grid.rows.map(\.row)
                for row in card.rows {
                    let line = grid.cardRow(row, of: card.rows)
                    same = same && line.cells.reduce(0, +) + line.undated == row.value
                }
                if !same { check(false, "\(what): the Over time card's numbers agree (\(card.context))") }
                overTimeCards += 1
                // The sheet's image (preview, Copy, Share, drag-out) is this card, in the tall panel.
                if range == nil, statistic.id == "cameras" {
                    let sheet = ShareImage.make(model: shown, accent: accent)?.png
                    check(sheet.map(pixelSize) == CGSize(width: 2400, height: 1800)
                          && sheet == ShareCardView(model: shown, accent: accent, layoutOverride: .tallPanel)?.png(accent: accent)
                          && sheet != ShareCardView(model: shown, accent: accent, layoutOverride: .standard)?.png(accent: accent),
                          "the share image of Cameras over time is its card, in the tall panel")
                    ShareImage.cleanUp()
                }
            }
        }
        check(overTimeCards >= 17, "every Over time card's numbers agree with the screen and each other (\(overTimeCards) cards)")
        var overTimeNamed: [String] = []
        for statistic in Statistic.standard where statistic.hasOverTime {
            defaults.set(ChartStyle.overTime.rawValue, forKey: "chartStyle.\(statistic.id)")
            let shown = await model(folderId, folder.name, sample: false, statistic, range: nil)
            await shown.countOverTimeIfNeeded()
            for text in shown.shareCard()?.texts ?? [] where text.contains("Invented trips") || text.contains("/") {
                overTimeNamed.append("\(statistic.id): \(text)")
            }
            defaults.removeObject(forKey: "chartStyle.\(statistic.id)")
        }
        check(overTimeNamed.isEmpty, "no Over time card of the folder names it or a path \(overTimeNamed)")
        // M37-04: the lens card, of a zoom, a prime and a phone's lens, at all time and over a short
        // range: its numbers are the page's, its charts the page's arrangement, and the sheet's image
        // (preview, Copy, Share, drag-out) is this card.
        var lensCards = 0
        for (lens, charts) in [("XF18-55mmF2.8-4 R LM OIS", 4), ("XF23mmF2 R WR", 3), ("iPhone 13 · main", 2)] {
            for range in [nil, ranges[2]] {
                let what = "the card of \(lens), \(range == nil ? "all time" : "a short range")"
                let shown = await model(sampleId, "Sample", sample: true, Statistic.standard.first { $0.id == "lenses" }!, range: range)
                await shown.openLensAndWait(lens)
                guard let page = shown.lensPage, let card = shown.lensCard(), let image = ShareImage.make(model: shown, accent: accent) else {
                    check(false, "\(what): made")
                    continue
                }
                check(card.page == page && card.page.charts.joined().count == charts
                      && card.facts.hasPrefix("\(page.item.photos.formatted()) photos · first used \(page.item.firstUsed!.year) · last used \(page.item.lastUsed!.year)")
                      && card.facts.contains("widest") == (page.kind != .phone)
                      && card.context == "Sample library · \(range == nil ? "All time" : "JAN 2022 – JUN 2023")"
                      && !card.texts.contains { $0.lowercased().contains("stops") },
                      "\(what): \(charts) charts, the page's numbers, no stops left (\(card.facts) | \(card.context))")
                check(pixelSize(image.png) == CGSize(width: 2400, height: 1800) && image.png == LensCardView(card: card).png(accent: accent)
                      && image.fileName == "Album Aster - \(lens).png" && image.fileURL?.lastPathComponent == image.fileName
                      && image.dragItem().hasItemConformingToTypeIdentifier("public.png"),
                      "\(what): the sheet's 2400 × 1800 image, named for the lens, and a drag carries it")
                // Back on the list, the image is the list's again.
                shown.closeLensPage()
                check(ShareImage.make(model: shown, accent: accent)?.fileName == "Album Aster - Photos by Lens.png", "\(what): after Back the list has its own card")
                lensCards += 1
                ShareImage.cleanUp()
            }
        }
        check(lensCards == 6, "the lens cards of three arrangements (\(lensCards))")
        // No photo of the lens in the range: no card and no button. And never the folder's name or path.
        let none = await model(sampleId, "Sample", sample: true, Statistic.standard.first { $0.id == "lenses" }!, range: nil)
        await none.openLensAndWait("XF50mmF2 R WR")
        await none.applyRange(DateRange(first: Month(key: "2016-01")!, last: Month(key: "2016-12")!))
        check(none.lensPage?.item.photos == 0 && none.lensCard() == nil && ShareImage.make(model: none, accent: accent) == nil, "a page with no photo in the range has no card")
        guard let kinds = try? MediaStore.inMemory(), let kindsId = try? kinds.importSource(LensKinds()).sourceId else {
            check(false, "a folder with lenses")
            return failures
        }
        let inFolder = await ScreenRenderer.storeModels("check-lens-cards", kinds, sourceId: kindsId, sourceName: "Invented trips")("lenses", nil, nil)
        var folderCards = 0, folderNamed: [String] = []
        let folderLenses = inFolder.groups["lenses"]?.filter { !$0.isUnknown } ?? []
        for row in folderLenses {
            await inFolder.openLensAndWait(row.key)
            guard let card = inFolder.lensCard() else { continue }
            folderCards += 1
            folderNamed += (card.texts + [card.fileName]).filter { text in text.contains("Invented trips") || text.contains(LensKinds().location) }
            inFolder.closeLensPage()
        }
        check(folderCards > 0 && folderCards == folderLenses.count && folderNamed.isEmpty, "no lens card of the folder names it or its path (\(folderCards) cards) \(folderNamed)")
        // The image, the clipboard and the file.
        let cameras = await model(sampleId, "Sample", sample: true, Statistic.standard.first { $0.id == "cameras" }!, range: nil)
        guard let image = ShareImage.make(model: cameras, accent: accent) else {
            check(false, "a share image is made")
            return failures
        }
        check(pixelSize(image.png) == CGSize(width: 2400, height: 1800), "the PNG is 2400 × 1800 (\(pixelSize(image.png)))")
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.igalness.albumaster.checkShareImage"))
        image.copy(to: pasteboard)
        check(pasteboard.data(forType: .png).map(pixelSize) == CGSize(width: 2400, height: 1800), "Copy puts a 2400 × 1800 PNG on the clipboard")
        pasteboard.releaseGlobally()
        let container = FileManager.default.temporaryDirectory.standardizedFileURL.path
        if let url = image.fileURL {
            check(FileManager.default.fileExists(atPath: url.path) && url.standardizedFileURL.path.hasPrefix(container),
                  "the file for Share and Drag is in the app's temporary folder (\(url.lastPathComponent))")
            check(image.dragItem().hasItemConformingToTypeIdentifier("public.png"), "a drag carries a PNG")
            let second = ShareImage.make(model: cameras, accent: accent)
            check(second?.fileURL.map { FileManager.default.fileExists(atPath: $0.path) } == true
                  && (try? FileManager.default.contentsOfDirectory(atPath: ShareImage.folder.path))?.count == 1,
                  "a new image replaces the old file")
            ShareImage.cleanUp()
            check(!FileManager.default.fileExists(atPath: ShareImage.folder.path), "clean-up leaves nothing behind")
        } else {
            check(false, "the file for Share and Drag is written")
        }
        return failures
    }

    private static func pixelSize(_ png: Data) -> CGSize {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return .zero }
        return CGSize(width: width, height: height)
    }
}
#endif
