import AsterCore
import Foundation
import SwiftUI

/// A lens's page (M36-04), and what a lens's name says of it (M33-03).
extension StatisticsModel {
    /// Reloads the statistics with the lens picker for the picked lens (M32-03: Focal lengths
    /// and Apertures): the one showing first, with its Over time where it is drawn so.
    func loadLensStatistics() async {
        let lensed = Statistic.standard.filter(\.hasLensPicker).sorted { a, _ in a == selected }
        let mine = serial
        let store = store, filters = filters, histogram = histogram
        let overTime = Set(lensed.filter(showsOverTime).map(\.id))
        let problems = ReadProblems()
        let (counted, crop) = await Self.counting(problems) {
            () -> ([String: ((groups: [GroupCount], dimension: String), OverTimeCounted?)], Double?) in
            let statistics = Statistics(store: store)
            var counted: [String: ((groups: [GroupCount], dimension: String), OverTimeCounted?)] = [:]
            for statistic in lensed {
                if overTime.contains(statistic.id) {
                    let (groups, grid) = Self.countWithOverTime(statistic, filters: filters, histogram: histogram, statistics: statistics)
                    counted[statistic.id] = (groups, grid)
                } else {
                    counted[statistic.id] = (Self.count(statistic, filters: filters, histogram: histogram, statistics: statistics), nil)
                }
            }
            let crop = filters.lens.flatMap { lens in ReadProblems.read { try statistics.cropFactor(forLens: lens, filters: filters) } ?? nil }
            return (counted, crop)
        }.value
        guard mine == serial, filters.lens == self.filters.lens else { return }
        note(problems)
        for statistic in lensed {
            guard let (groups, grid) = counted[statistic.id] else { continue }
            self.groups[statistic.id] = groups.groups
            countedBy[statistic.id] = groups.dimension
            overTimeCounted[statistic.id] = showsOverTime(statistic) ? grid : nil
        }
        lensCropFactor = crop
        countAhead()
    }

    /// "Stops left on the table": photos at ISO 3,200 or above, two or more stops down, for the
    /// filters showing (the source, the range, the picked lens), from Stops down's own counts.
    var stopsOnTheTable: Int? {
        guard let groups = groups["stopsDown"], countedBy["stopsDown"].flatMap(DimensionRegistry.standard.dimension)?.isStopsDown == true
        else { return nil }
        return StopsDown.foldHighISO(groups).onTheTable
    }

    /// A lens's maximum and where it came from, in the list's small type: "MAX f/1.4 · FROM THE
    /// FILE", "MAX f/2.8–4 · FROM ITS NAME". `nil` for a lens with none (or not worked out yet).
    func maximumLine(for lens: String) -> String? {
        guard let summary = store.maximums.current.summary(scope: isSample ? .sample : .library, lens: lens) else { return nil }
        func f(_ value: Double) -> String {
            let tenth = (value * 10).rounded() / 10
            return tenth == tenth.rounded() ? "\(Int(tenth))" : String(format: "%.1f", tenth)
        }
        let range = abs(summary.narrowest - summary.widest) < 0.05 ? "f/\(f(summary.widest))" : "f/\(f(summary.widest))–\(f(summary.narrowest))"
        return "Max \(range) · \(summary.origin.words)"
    }

    /// Opens the page of `lens` (a row of the Lenses list): the list stays until it is counted.
    func openLens(_ lens: String) {
        guard selected.id == "lenses", !showsGear, lensPage == nil,
              groups[selected.id]?.contains(where: { !$0.isUnknown && $0.key == lens }) == true else { return }
        Task { await countLensPage(lens) }
    }

    /// Back to the list, which is as it was left. Its counts follow where the range moved
    /// meanwhile and they have not been made yet.
    func closeLensPage() {
        dropLensPage()
        if staleForRange.contains(selected.id), !dragging { Task { await recountForRange(keepOrder: false) } }
    }

    func dropLensPage() {
        lensPageSerial += 1
        lensPageCount?.cancel()
        lensPageCount = nil
        lensPhotos = nil
        if lensPage != nil { lensPage = nil }
    }

    /// - Parameter rangeOnly: nothing but the range changed.
    func recountLensPage(rangeOnly: Bool = false) async {
        if let lens = lensPage?.lens { await countLensPage(lens, reuse: rangeOnly) }
    }

    func countKnownLensesAhead() {
        guard knownLenses?.covers(filters) != true else { return }
        let store = store, filters = filters, mine = knownLensesSerial
        Task { [weak self] in
            let counted = await Task.detached(priority: .background) { try? Statistics(store: store).knownLenses(filters: filters) }.value
            guard let self, mine == knownLensesSerial, let counted else { return }
            knownLenses = counted
        }
    }

    /// The photos changed, or are changing.
    func forgetKnownLenses() {
        knownLensesSerial += 1
        knownLenses = nil
        // The page showing too: its next tick asks the store.
        lensPhotos = nil
    }

    /// Counts the page of `lens` in one pass off the main thread, for the filters as they are now.
    private func countLensPage(_ lens: String, reuse: Bool = false) async {
        lensPageSerial += 1
        let mine = lensPageSerial, photosSerial = knownLensesSerial
        lensPageCount?.cancel()
        let store = store, filters = filters, histogram = histogram, photoCount = photoCount
        // A tick adds up the photos already counted; the store is asked when they may have changed.
        let held = reuse ? lensPhotos.flatMap { $0.covers(lens, filters) ? $0 : nil } : nil
        let known = knownLenses.flatMap { $0.covers(filters) ? $0 : nil }
        let count = Task.detached(priority: .userInitiated) { () -> (LensPhotos, LensPage)? in
            guard let photos = try? held ?? Statistics(store: store).lensPhotos(lens, filters: filters, known: known) else { return nil }
            return (photos, photos.page(range: filters.dateRange, track: histogram))
        }
        lensPageCount = count
        guard let (photos, page) = await count.value, mine == lensPageSerial else { return }
        // Held only while they are still the sources' photos.
        lensPhotos = photosSerial == knownLensesSerial ? photos : nil
        // The range or the sources moved meanwhile: counted once more.
        guard filters == self.filters else { return await countLensPage(lens, reuse: reuse) }
        // Any hover ends with the list; the highlight would still be there on Back.
        hoveredKey = nil
        hoveredSegment = nil
        lensPage = page
        // The band's label and count change with the page, as with a chart (M15-00).
        if countedRange != filters.dateRange {
            rangeCount = filters.dateRange.map(histogram.photos(in:)) ?? photoCount
            countedRange = filters.dateRange
        }
    }
}
