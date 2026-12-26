#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M36-04: a lens's page without a click (`-isolated -checkLensPage`), on the sample, the large
/// invented store, the crowded invented lenses and the invented lens kinds (M37), all in memory. Its numbers are the views' for
/// every lens and five ranges; its parts fit at the minimum window, the default one and
/// 1440 × 900; Back shows the list as it was left, pixel for pixel; and what opens and leaves it.
/// Returns the failures.
@MainActor
enum LensPageCheck {
    typealias C = InteractionCheck
    private static var failures: [String] = []
    private static func check(_ ok: Bool, _ what: String) {
        FileHandle.standardError.write(Data("  \(ok ? "ok  " : "FAIL") \(what)\n".utf8))
        if !ok { failures.append(what) }
    }
    /// Many of one kind, reported as one line.
    private static func check(_ wrong: [String], of count: Int, _ what: String) {
        check(wrong.isEmpty && count > 0, "\(what) (\(count))" + (wrong.isEmpty ? "" : ": \(wrong.count) wrong: " + wrong.prefix(5).joined(separator: "; ")))
    }

    private struct Shelf {
        let name: String
        let store: MediaStore
        let sourceId: Int64?
        let items: [MediaItem]
    }

    private static func shelves() throws -> [Shelf] {
        func items(_ source: some LibrarySource) throws -> [MediaItem] {
            var items: [MediaItem] = []
            _ = try source.scan { items.append($0) }
            return items
        }
        let sample = try MediaStore.inMemory(), large = try MediaStore.inMemory(), crowded = try MediaStore.inMemory()
        let id = try sample.importSource(SampleSource()).sourceId
        try LargeInventedSource.addAll(to: large)
        _ = try crowded.importSource(CrowdedLenses())
        let kinds = try MediaStore.inMemory()
        _ = try kinds.importSource(LensKinds())
        return [Shelf(name: "sample", store: sample, sourceId: id, items: try items(SampleSource())),
                Shelf(name: "large", store: large, sourceId: nil, items: try (0...2).flatMap { try items(LargeInventedSource(part: $0)) }),
                Shelf(name: "crowded", store: crowded, sourceId: nil, items: try items(CrowdedLenses())),
                Shelf(name: "kinds", store: kinds, sourceId: nil, items: try items(LensKinds()))]
    }

    static func run() async -> [String] {
        guard let shelves = try? shelves() else { return ["the invented stores"] }
        // `-lensPagePart leaving`: that part alone (numbers, fit, reading, back, leaving, rescan).
        let only = UserDefaults.standard.string(forKey: "lensPagePart")
        func runs(_ part: String) -> Bool { only == nil || only == part }
        // The numbers off the main thread, beside the screens: neither waits for the other.
        let counted = runs("numbers") ? shelves : []
        async let numbers = Task.detached { await withTaskGroup(of: (Int, [String]).self) { group in
            for shelf in counted { group.addTask { Self.numbers(shelf) } }
            return await group.reduce(into: (0, [String]())) { $0.0 += $1.0; $0.1 += $1.1 }
        } }.value
        if runs("fit") {
            for shelf in shelves { await fit(shelf) }
            await names()
        }
        if runs("reading") { await reading(shelves[0]) }
        if runs("back") { await back(shelves[1]) }
        if runs("leaving") { await leaving(shelves[1]) }
        if runs("rescan") { await rescan() }
        let (compared, wrong) = await numbers
        if runs("numbers") { check(wrong, of: compared, "a lens on a range has the views' numbers, and a direct count's") }
        return failures
    }

    // MARK: numbers

    nonisolated private static func ranges(_ track: MonthHistogram) -> [DateRange?] {
        guard let start = track.start, let end = track.end else { return [nil] }
        let middle = start.advanced(by: ((end.year - start.year) * 12 + end.month - start.month) / 2)
        return [nil, DateRange(first: middle, last: end), DateRange(first: middle.advanced(by: -11), last: middle),
                DateRange(first: end.advanced(by: -30), last: end.advanced(by: -7)), DateRange(first: nil, last: middle)]
    }

    /// Every lens of the store with five ranges: the page against the views with the lens picked,
    /// and years and cameras against the photos themselves.
    nonisolated private static func numbers(_ shelf: Shelf) -> (Int, [String]) {
        let statistics = Statistics(store: shelf.store), base = FilterSet(sourceIds: shelf.sourceId.map { [$0] })
        guard let track = try? statistics.monthHistogram(filters: base),
              let lenses = try? statistics.groupedCounts(.lensName, filters: base).filter({ !$0.isUnknown }) else { return (0, ["\(shelf.name): no lenses"]) }
        var compared = 0, wrong: [String] = []
        func statistic(_ id: String) -> Statistic { Statistic.standard.first { $0.id == id }! }
        // The photos by clean lens name.
        let photos = Dictionary(grouping: shelf.items.filter { $0.kind == .photo && $0.lens != nil }) { CleanUp.phoneLensLabel($0.lens!) ?? $0.lens! }
        for lens in lenses {
            for range in ranges(track) {
                compared += 1
                var filters = base
                filters.dateRange = range
                guard let item = try? statistics.lensPage(lens.key, filters: filters, track: track).item else { wrong.append("\(lens.key): no page"); continue }
                filters.lens = lens.key
                func view(_ id: String) -> [SummaryRow] {
                    let dimension = statistic(id).dimension(lens: lens.key)
                    let groups = (try? statistics.groupedCounts(dimension, filters: filters)) ?? []
                    return StatisticSummary(groups: groups, statistic: statistic(id).withDimension(dimension), chart: .bar).chartRows
                }
                var differ: [String] = []
                if item.focalLengths.rows != view("focalLengths") { differ.append("focal lengths") }
                if item.apertures.rows != view("apertures") { differ.append("apertures") }
                if let left = item.stopsLeft {
                    let groups = (try? statistics.groupedCounts(statistic("stopsDown").dimension(lens: lens.key), filters: filters)) ?? []
                    if left != StopsDown.foldHighISO(groups).onTheTable { differ.append("stops left") }
                }
                // Straight from the photos: how many, by year or month, and by camera.
                let bounds = range.map { ($0.first ?? track.start!, $0.last ?? track.end!) }
                let own = (photos[lens.key] ?? []).filter { photo in
                    guard let (first, last) = bounds else { return true }
                    guard let month = photo.captureDate.flatMap({ Month(key: String($0.prefix(7))) }) else { return false }
                    return (range?.first == nil || month >= first) && month <= last
                }
                if item.photos != own.count { differ.append("photos \(item.photos), \(own.count) counted") }
                let length = item.byMonth ? 7 : 4
                let times = Dictionary(grouping: own.compactMap { $0.captureDate.map { String($0.prefix(length)) } }, by: { $0 }).mapValues(\.count)
                if Dictionary(uniqueKeysWithValues: item.timeline.rows.filter { $0.value > 0 }.map { ($0.key, $0.value) }) != times { differ.append("years") }
                let cameras = Dictionary(grouping: own.filter { $0.modelRaw != nil }, by: { $0.modelRaw! }).mapValues(\.count).values.sorted(by: >)
                let others = cameras.dropFirst(LensPage.cameras).reduce(0, +)
                if item.companions.rows.map(\.value) != cameras.prefix(LensPage.cameras) + (others > 0 ? [others] : []) { differ.append("cameras") }
                if !differ.isEmpty { wrong.append("\(shelf.name) \(lens.key), \(range.map { "\($0.first?.key ?? "")…\($0.last?.key ?? "")" } ?? "all time"): \(differ.joined(separator: ", "))") }
            }
        }
        FileHandle.standardError.write(Data("  \(shelf.name): \(lenses.count) lenses, \(compared) pages compared\n".utf8))
        return (compared, wrong)
    }

    // MARK: on screen

    /// The statistics screen in a window beyond the screen's edge.
    @MainActor private final class Stage {
        let window: NSWindow
        let host: NSView
        let model: StatisticsModel

        init(_ model: StatisticsModel, size: CGSize) {
            self.model = model
            window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: -6000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            host = NSHostingView(rootView: StatisticsView(model: model).environment(\.accentColors, AccentColors(rgb: AccentChoice.default.rgb))
                .environment(\.colorScheme, .dark))
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderBack(nil)
            window.setFrameOrigin(NSPoint(x: -6000, y: -6000))
            host.layoutSubtreeIfNeeded()
        }

        /// Its view goes too: left in the window it went on laying out the model's next page, and its
        /// frames landed among those of the window being checked.
        func close() {
            window.orderOut(nil)
            window.contentView = nil
        }

        func settle(_ milliseconds: Int = 60) async {
            host.layoutSubtreeIfNeeded()
            await C.settle(milliseconds)
            host.layoutSubtreeIfNeeded()
        }

        func bitmap() -> Data? {
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
            host.cacheDisplay(in: host.bounds, to: rep)
            return rep.bitmapData.map { Data(bytes: $0, count: rep.bytesPerRow * rep.pixelsHigh) }
        }

        /// The bitmap once it stops changing: a chart that is still fading in is not what the user
        /// is left with. Three alike in a row, or `nil` when it never stands still.
        func stillBitmap() async -> Data? {
            var last = bitmap(), alike = 1
            for _ in 0..<40 {
                await settle(100)
                let next = bitmap()
                alike = next == last ? alike + 1 : 1
                last = next
                if alike == 3 { return last }
            }
            return nil
        }

        /// Where two bitmaps differ, in points from the top left, and by how much; empty when they do not.
        func difference(_ one: Data?, _ other: Data?) -> String {
            guard let one, let other, one != other, one.count == other.count,
                  let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return "" }
            var box = (left: Int.max, top: Int.max, right: 0, bottom: 0), count = 0, most = 0
            let row = rep.bytesPerRow, pixel = rep.bitsPerPixel / 8, scale = rep.pixelsHigh / Int(host.bounds.height)
            one.withUnsafeBytes { a in other.withUnsafeBytes { b in
                for index in 0..<a.count where a[index] != b[index] {
                    let x = index % row / pixel / scale, y = index / row / scale
                    box = (min(box.left, x), min(box.top, y), max(box.right, x), max(box.bottom, y))
                    count += 1
                    most = max(most, abs(Int(a[index]) - Int(b[index])))
                }
            } }
            return ": \(count) values differ, by \(most) at most, in \(box)"
        }

        /// The list's scroll view: the one with more in it than it shows.
        var scroll: NSScrollView? {
            var queue: [NSView] = [host]
            while let next = queue.popLast() {
                if let scroll = next as? NSScrollView, let document = scroll.documentView, document.frame.height > scroll.contentView.bounds.height + 1 { return scroll }
                queue += next.subviews
            }
            return nil
        }
    }

    private static var made = 0
    private static func model(_ shelf: Shelf, _ id: String = "lenses") async -> StatisticsModel {
        made += 1
        return await ScreenRenderer.storeModels("check-lens-page-\(made)", shelf.store, sourceId: shelf.sourceId, sourceName: shelf.name)(id, nil, nil)
    }

    /// Every lens's page at three sizes: the column inside its height, the name on two lines at
    /// most, its size the one a layout of every size would take, and in the charts every label
    /// inside the chart and none over another.
    @discardableResult private static func fit(_ shelf: Shelf) async -> [String: [DrawnName]] {
        var drawn: [String: [DrawnName]] = [:]
        let model = await model(shelf)
        let lenses = (model.groups["lenses"] ?? []).filter { !$0.isUnknown }.map(\.key)
        for (size, name) in [(ContentView.minimumSize, "minimum"), (ContentView.defaultSize, "default"), (CGSize(width: 1440, height: 900), "1440 × 900")] {
            let stage = Stage(model, size: size)
            defer { stage.close() }
            var wrong: [String] = [], cut = 0, kinds: Set<LensKind> = [], phoneLines: Set<Int> = []
            var names: [DrawnName] = []
            for lens in lenses {
                LensPageFit.reset()
                await model.openLensAndWait(lens)
                await stage.settle(30)
                _ = await C.wait(timeout: 2) { stage.host.layoutSubtreeIfNeeded(); return LensPageFit.frames["facts"] != nil && LensPageFit.frames["panel"] != nil }
                guard let page = model.lensPage, page.lens == lens, let facts = LensPageFit.frames["facts"], let title = LensPageFit.frames["name"],
                      let panel = LensPageFit.frames["panel"], let column = LensPageFit.frames["column"] else { wrong.append("\(lens): not drawn"); continue }
                if facts.maxY > panel.maxY + 0.5 { wrong.append("\(lens): column ends at \(facts.maxY), panel at \(panel.maxY)") }
                if facts.maxX > column.minX + LensPageFacts.width + 0.5 { wrong.append("\(lens): column too wide") }
                let space = column.maxY - facts.minY, step = LensPageFacts.step(for: page, height: space)
                let real = LensPageFacts.measuredStep(for: page, height: space)
                if step != real { wrong.append("\(lens): \(step), measured \(real)") }
                if step.cuts { cut += 1 }
                let font = NSFont(name: Typography.displayFontName, size: step.name)!
                // Its lines are the words the arithmetic put on them: none broken, at a slash or a hyphen either.
                if !step.cuts {
                    let lines = (title.height / ceil(font.ascender - font.descender + font.leading)).rounded()
                    if Int(lines) != LensPageFacts.lines(of: page, font: font).count { wrong.append("\(lens): name on \(Int(lines)) lines") }
                    names.append(DrawnName(page: page, size: font.pointSize, lines: Int(lines)))
                }
                if title.height > (font.ascender - font.descender) * 2.2 { wrong.append("\(lens): name on more than two lines") }
                for (chart, size) in LensPageFit.charts {
                    let layout = PageChartLayout(chart, of: page.item, in: size), bounds = CGRect(origin: .zero, size: size).insetBy(dx: -0.5, dy: -0.5)
                    for (index, label) in layout.labels.enumerated() {
                        if !bounds.contains(label.rect) { wrong.append("\(lens) \(chart): \"\(label.text)\" outside") }
                        for other in layout.labels.dropFirst(index + 1) where other.rect.insetBy(dx: 0.5, dy: 0.5).intersects(label.rect) {
                            wrong.append("\(lens) \(chart): \"\(label.text)\" over \"\(other.text)\"")
                        }
                    }
                    if layout.bars.contains(where: { !bounds.contains($0.rect) }) { wrong.append("\(lens) \(chart): a bar outside") }
                }
                // Its kind's charts, and no other: a chart alone in its row as wide as two.
                let drawable = page.charts.joined().filter { $0.nothing(page.item) == nil }
                if Set(LensPageFit.charts.keys) != Set(drawable) { wrong.append("\(lens), \(page.kind): drew \(LensPageFit.charts.keys.map(\.id).sorted())") }
                for row in page.charts where row.count == 1 {
                    if let size = LensPageFit.charts[row[0]], abs(size.width - (panel.width - 48)) > 1 { wrong.append("\(lens) \(row[0]): \(size.width) wide in \(panel.width)") }
                }
                kinds.insert(page.kind)
                if page.kind == .phone, page.lines.contains(where: { ["widest", "stopsLeft", "focal"].contains($0.id) }) { wrong.append("\(lens): a phone's lens with a maximum") }
                // A phone lens's name breaks at its dot or not at all, and then the dot is gone.
                if page.kind == .phone, !step.cuts {
                    let lines = LensPageFacts.lines(of: page, font: font)
                    if lines != [page.item.label.uppercased()], lines != page.nameParts.map({ $0.uppercased() }) { wrong.append("\(lens): broken as \(lines)") }
                    phoneLines.insert(lines.count)
                }
                model.closeLensPage()
                await stage.settle(5)
            }
            drawn[name] = names
            // M38b-00: the names the store shows, each on one line.
            if shelf.name == "sample" {
                for lens in ["XF18-55mmF2.8-4 R LM OIS", "XF23mmF2 R WR", "iPhone 13 · main"] {
                    let one = names.first { $0.page.lens == lens }
                    check(one?.lines == 1, "\(name): \(lens) on one line (\(one.map { "\(Int($0.size)) points, \($0.lines)" } ?? "not drawn"))")
                }
            }
            // M38-00a: the kind takes nothing from the name. One that would have room in another's type,
            // on no more lines than that one takes, is drawn no smaller; but one line comes before
            // larger type (M38b-00).
            for one in names {
                for other in names where other.size > one.size && other.page.kind != one.page.kind {
                    let lines = LensPageFacts.lines(of: one.page, font: LensPageFacts.font(other.size))
                    if lines.count <= min(one.lines, other.lines), LensPageFacts.fits(lines, LensPageFacts.font(other.size)) {
                        wrong.append("\(one.page.lens), \(one.page.kind), at \(Int(one.size)) points; \(other.page.lens), \(other.page.kind), at \(Int(other.size))")
                    }
                }
            }
            if shelf.name == "kinds" {
                let short = names.first { $0.page.lens == "iPad · main" }, long = names.first { $0.page.lens == "iPhone 16 Pro Max · ultra wide" }
                // The minimum window is too low for two lines: one, in the smallest type.
                check(short?.lines == 1 && (long?.lines == 2 || name == "minimum" && long?.size == 32),
                      "\(name): a phone lens's name on one line (\(Int(short?.size ?? 0)) points), and a long one on \(long?.lines ?? 0) (\(Int(long?.size ?? 0)) points)")
            }
            check(wrong, of: lenses.count, "\(shelf.name), \(name): every lens's page fits, its kind's charts (\(kinds.map { "\($0)" }.sorted().joined(separator: ", "))), "
                  + "\(cut) names cut in the middle, phone lenses' names on \(phoneLines.sorted()) lines")
        }
        return drawn
    }

    private struct DrawnName {
        let page: LensPage
        let size: CGFloat, lines: Int
    }

    /// M38b-00: one line first. A name for each branch of the rule, as a prime's and as a zoom's;
    /// and a phone lens's name on one line, with its dot, and on two, without.
    private static func names() async {
        func shelf(zooms: Bool) -> Shelf? {
            guard let store = try? MediaStore.inMemory(), (try? store.importSource(NamedLenses(zooms: zooms))) != nil else { return nil }
            return Shelf(name: zooms ? "named zooms" : "named primes", store: store, sourceId: nil, items: [])
        }
        guard let primeShelf = shelf(zooms: false), let zoomShelf = shelf(zooms: true) else { return check(false, "the named lenses") }
        let primes = await fit(primeShelf), zooms = await fit(zoomShelf)
        for (window, drawn) in primes.sorted(by: { $0.key < $1.key }) {
            var wrong: [String] = []
            for (lens, size) in NamedLenses.oneLine {
                guard let prime = drawn.first(where: { $0.page.lens == lens }), let zoom = zooms[window]?.first(where: { $0.page.lens == lens }),
                      prime.page.kind == .prime, zoom.page.kind == .zoom else { wrong.append("\(lens): not a prime and a zoom"); continue }
                if prime.size != zoom.size || prime.lines != zoom.lines { wrong.append("\(lens): \(prime.size) on \(prime.lines) as a prime, \(zoom.size) on \(zoom.lines) as a zoom") }
                // Two lines, but where the window is too low for two and one takes the smallest type.
                let lines = size == nil && !(window == "minimum" && prime.size == 32) ? 2 : 1
                if prime.lines != lines { wrong.append("\(lens): on \(prime.lines) lines at \(prime.size)") }
                // A low window may have no room for the largest type.
                if let size, prime.size > size || (window == "1440 × 900" && prime.size != size) { wrong.append("\(lens): \(prime.size) points, not \(size)") }
            }
            check(wrong, of: NamedLenses.oneLine.count, "\(window): a name for each size on one line, and one for two lines, the same as a prime's and as a zoom's")
        }
    }

    /// M37-03: what VoiceOver reads on each kind of page, in its order: the way back, Share image,
    /// the name, the photos, the lines, then one sentence for each chart drawn, and nothing else.
    /// And a row of the list: a button that says its lens, photos and share. And M37-00c: a name
    /// cut in a chart is cut with the one character "…".
    private static func reading(_ shelf: Shelf) async {
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let model = await model(shelf), stage = Stage(model, size: ContentView.defaultSize)
        defer { stage.close() }
        await stage.settle(500)
        func text(_ node: AXNode) -> String { [node.axLabel, node.axValue].compactMap { $0 }.first { !$0.isEmpty } ?? "" }
        let rows = model.summary(for: model.selected)!.listRows.filter { !$0.isOther }
        let buttons = C.descendants(stage.host).filter { $0.axRole == NSAccessibility.Role.button.rawValue }.map(text)
        check(rows.filter { !buttons.contains($0.spokenRow) }.map(\.label), of: rows.count, "a row of the list is a button that reads as \"\(rows[0].spokenRow)\"")
        for lens in ["XF18-55mmF2.8-4 R LM OIS", "XF23mmF2 R WR", "iPhone 13 · main"] {
            await model.openLensAndWait(lens)
            await stage.settle(400)
            guard let page = model.lensPage else { check(false, "\(lens): a page"); continue }
            let nodes = C.descendants(stage.host).filter { ($0.axIdentifier ?? "").hasPrefix("lensPage.") || $0.axIdentifier == "statistics.shareImage" }
            // `descendants` lists the last first.
            var read: [String] = []
            for node in nodes.reversed() where !text(node).isEmpty && read.last != text(node) { read.append(text(node)) }
            let photos = "\(page.item.photos.formatted()), \(page.item.photosNoun), \(page.item.shareLine)"
            let expected = ["All lenses", "Share image", page.item.label, photos] + page.lines.map(\.text) + page.charts.joined().map { $0.spoken(page.item) }
            check(read.map { $0.lowercased() } == expected.map { $0.lowercased() }, "\(page.kind): read in order, only what is drawn (\(read.count) things)" + (read == expected ? "" : ": \(read)"))
            model.closeLensPage()
            await stage.settle(100)
        }
        let cut = PageChartMetrics.screen.fitted("ONE HUNDRED MEGAPIXEL MARK IV", within: 130)
        check(cut.contains("\u{2026}") && !cut.contains("..") && PageChartMetrics.screen.width(cut) <= 130, "a camera's name is cut with one ellipsis character (\(cut))")
    }

    /// The list before a page and after Back, as bitmaps, in every state it can be left in.
    private static func back(_ shelf: Shelf) async {
        // `-lensPageStyle overTime`: that kind of chart alone.
        let onlyStyle = UserDefaults.standard.string(forKey: "lensPageStyle")
        for size in [ContentView.minimumSize, ContentView.defaultSize] {
            for style in [ChartStyle.bar, .pie, .overTime] where onlyStyle == nil || onlyStyle == style.rawValue {
                for split in [nil, Split(id: "stopsDownSplit")] where split == nil || style == .bar {
                    for smaller in [false, true] {
                        let model = await model(shelf)
                        model.setChartStyle(style, for: model.selected)
                        await model.applySplit(split, for: model.selected)
                        model.setSmallerOpen(smaller, for: model.selected)
                        let stage = Stage(model, size: size)
                        defer { stage.close() }
                        await stage.settle(500)
                        let what = "\(Int(size.width)) wide, \(style), split \(split?.id ?? "none"), Smaller items \(smaller ? "open" : "closed")"
                        guard let scroll = stage.scroll else { check(false, "\(what): the list scrolls"); continue }
                        let far = scroll.documentView!.frame.height - scroll.contentView.bounds.height
                        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(97, far)))
                        scroll.reflectScrolledClipView(scroll.contentView)
                        await stage.settle(300)
                        let place = scroll.contentView.bounds.origin.y, before = await stage.stillBitmap()
                        let row = model.summary(for: model.selected)?.listRows.first { !$0.isOther }?.key ?? ""
                        await model.openLensAndWait(row)
                        await stage.settle(200)
                        let page = stage.bitmap()
                        model.closeLensPage()
                        await stage.settle(400)
                        let after = await stage.stillBitmap()
                        check(before != nil && before == after && page != before && place > 0 && stage.scroll?.contentView.bounds.origin.y == place,
                              "\(what): after Back the list is as it was, pixel for pixel, scrolled by \(Int(place))" + stage.difference(before, after))
                    }
                }
            }
        }
    }

    /// A rescan ends while a page shows and the range is let go before the closing count lands:
    /// the page has the new photos, not a sum of those it held.
    private static func rescan() async {
        for wait in [0, 5, 20, 60] {
            guard let store = try? MediaStore.inMemory(), (try? store.importSource(CrowdedLenses())) != nil else { return check(false, "the crowded store") }
            let model = await model(Shelf(name: "crowded", store: store, sourceId: nil, items: []))
            check(model.canSaveView, "the list can be saved as a view")
            model.scanInProgress = true
            await model.openLensAndWait(CrowdedLenses.zoom)
            check(!model.canSaveView, "a page cannot")
            _ = try? store.importSource(CrowdedLenses(more: 500))
            model.scanInProgress = false
            let load = Task { await model.load() }
            await C.settle(wait)
            let range = DateRange(first: Month(year: 2013, month: 1), last: Month(year: 2015, month: 12))
            model.setRange(range, final: true)
            await load.value
            await C.settle(1_500)
            var filters = FilterSet()
            filters.dateRange = range
            let now = (try? Statistics(store: store).lensPage(CrowdedLenses.zoom, filters: filters, track: model.histogram).item.photos) ?? -1
            check(now > 500 && model.lensPage?.item.photos == now,
                  "a rescan ends, the range is let go \(wait) ms later: the page has \(model.lensPage?.item.photos ?? -1) photos of \(now)")
        }
    }

    /// What opens a page and what leaves it, by the rows' own buttons.
    private static func leaving(_ shelf: Shelf) async {
        // As InteractionCheck does: SwiftUI builds the accessibility tree the rows are found in.
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let model = await model(shelf)
        check(model.lensPage == nil, "the screen starts on the list")
        model.setSmallerOpen(true, for: model.selected)
        let stage = Stage(model, size: CGSize(width: 1440, height: 2600))
        defer { stage.close() }
        await stage.settle(500)
        func row(_ label: String) -> AXNode? {
            C.descendants(stage.host).first { $0.axRole == NSAccessibility.Role.button.rawValue && ($0.axLabel ?? "").lowercased().hasPrefix(label.lowercased()) }
        }
        let summary = model.summary(for: model.selected)!
        let named = summary.listRows.filter { !$0.isOther }, opened = summary.smallerRows
        var wrong: [String] = []
        let tried = [named.first, named.last, opened.first, opened.last].compactMap { $0 }
        for lens in tried {
            guard PressChecks.press(row(lens.label)) else { wrong.append("\(lens.label): no button"); continue }
            if !(await C.wait(timeout: 3, { model.lensPage?.lens == lens.key })) { wrong.append("\(lens.label): no page") }
            await stage.settle(100)
            if row(lens.label) != nil { wrong.append("\(lens.label): the list under the page is still read out") }
            if !PressChecks.press(C.descendants(stage.host).first { $0.axIdentifier == "lensPage.back" }) { wrong.append("no Back") }
            if !(await C.wait(timeout: 2, { model.lensPage == nil })) { wrong.append("\(lens.label): Back") }
            await stage.settle(100)
        }
        check(wrong, of: tried.count, "a press on a row opens its lens, opened Smaller items rows too, and Back closes it")
        let openRow = row(opened[0].label) != nil
        PressChecks.press(C.descendants(stage.host).first { $0.axIdentifier == "statistics.smallerItems" })
        _ = await C.wait(timeout: 2) { row(opened[0].label) == nil }
        check(openRow && model.lensPage == nil && row(opened[0].label) == nil, "Smaller items closes its rows and opens no page")

        let lens = named[0].key
        func leaves(_ what: String, _ act: () async -> Void) async {
            await model.openLensAndWait(lens)
            let open = model.lensPage != nil
            await act()
            _ = await C.wait(timeout: 3) { model.lensPage == nil }
            check(open && model.lensPage == nil, "\(what) leaves the page")
            model.place = .statistic(Statistic.standard.first { $0.id == "lenses" }!)
            await stage.settle(300)
            check(model.lensPage == nil, "and coming back shows the list")
        }
        func statistic(_ id: String) -> Statistic { Statistic.standard.first { $0.id == id }! }
        await leaves("another view of tab 04") { model.place = .statistic(statistic("apertures")) }
        await leaves("another tab") { model.open(StripTab.all[1]) }
        await leaves("My gear") { model.place = .gear }

        // The page follows the range.
        await model.openLensAndWait(lens)
        let all = model.lensPage!.item.photos
        let first = model.lensPage!.item.firstUsed!, start = model.histogram.start!
        let year = DateRange(first: first, last: first.advanced(by: 11))
        model.setRange(year, final: true)
        _ = await C.wait(timeout: 5) { model.lensPage?.range == year }
        check(model.lensPage.map { $0.item.byMonth && $0.item.photos < all && $0.item.photos > 0 } == true, "a year's range counts the page again, by month")
        model.closeLensPage()
        model.setRange(nil, final: true)
        _ = await C.wait(timeout: 5) { model.countedRange == nil }
        // A lens that is not in the store's first months.
        var late: Month?
        for lens in named where late == nil {
            await model.openLensAndWait(lens.key)
            late = model.lensPage?.item.firstUsed.flatMap { $0 > start ? $0 : nil }
            if late == nil { model.closeLensPage() }
        }
        check(late != nil, "a lens first used after the store's first month")
        if let late {
            model.setRange(DateRange(first: start, last: late.advanced(by: -1)), final: true)
            _ = await C.wait(timeout: 5) { model.lensPage?.item.photos == 0 }
            await stage.settle(200)
            let said = C.descendants(stage.host).contains { ($0.axLabel ?? $0.axValue ?? "").contains("No photos with this lens in this range.") }
            check(model.lensPage?.item.photos == 0 && said, "a range without the lens keeps the page and says so")
        }
        model.closeLensPage()
        // The list is counted for the range chosen on the page.
        await stage.settle(500)
        check(model.countedRange == model.dateRange, "after Back the list is counted for the range set on the page")
    }
}
#endif
