#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M32-02: the row of views under the strip at the minimum window (1240 × 720 under the title
/// bar), part of the width checks (`ControlWidthChecks`, so `check-clicks-and-keys.sh` and
/// `-onlyControlWidths`), and alone with `-onlyLensesRow`. On the sample, tabs and views chosen by
/// accessibility presses:
/// - the strip's seven names and SAVED on one line (also in the width checks);
/// - the row's four views on one line, in order, none taller than a line, inside the window; and
///   the row as M33 will draw it, with Stops down as a fifth name, as wide as it measures, fits
///   the window's width with room to spare;
/// - on each view of tab 04 the chart panel is exactly the row's height shorter than on Cameras,
///   and the type does not shrink: the row's names are measured at their one size;
/// - only the list scrolls: the totals under the list are inside the window, and at least four
///   whole rows show.
@MainActor
enum LensesRowChecks {
    typealias C = InteractionCheck

    static func run() async {
        guard let window = C.window, let screen = window.screen?.visibleFrame else { return C.check(false, "a window for the row of views") }
        let before = window.frame
        if !C.exists("back") {
            guard let sample = C.element("tile.sample") else { return C.check(false, "a sample tile") }
            await C.click(sample, x: 0.96, y: 0.68)
            guard await C.wait(timeout: 10, { C.exists("back") }) else { return C.check(false, "the sample's statistics open") }
        }
        window.setContentSize(ContentView.minimumSize)
        window.setFrameTopLeftPoint(NSPoint(x: screen.minX, y: screen.maxY))
        await C.settle(500)
        let width = window.contentView?.frame.width ?? 0
        // The content view runs under the title bar too, so only its width is the window's minimum.
        C.check(abs(width - ContentView.minimumSize.width) < 1,
                "the window is at its minimum size (\(Int(width)) wide; \(Int(window.contentLayoutRect.height)) under the title bar)")

        // The strip's seven names and SAVED.
        await C.show("cameras")
        await C.settle(400)
        let strip = StripTab.all.compactMap { C.element("statistic.\($0.id)")?.axFrame }
        let saved = C.element("statistics.saved")?.axFrame
        C.check(strip.count == 7 && strip.allSatisfy { abs($0.midY - strip[0].midY) < 1 && $0.height <= 46 }
                && zip(strip, strip.dropFirst()).allSatisfy { $0.maxX < $1.minX }
                && saved.map { $0.minX > strip.last!.maxX && $0.maxX <= window.frame.maxX + 0.5 } == true,
                "the strip's seven names and SAVED are on one line")
        C.check(!C.exists("lensView.lenses"), "on Cameras there is no row of views")
        let cameraPanel = ScreenFit.chartPanelHeight

        // The row, measured with the five names M33 shows.
        let room = width - 72
        let four = LensViewsRow.width(StripTab.lenses.places.map(\.title))
        let five = LensViewsRow.width(StripTab.lensViewTitlesWithStopsDown)
        let lineHeight = NSHostingController(rootView: LensViewLabel(title: "Stops down")).sizeThatFits(in: CGSize(width: 1000, height: 1000)).height
        C.check(five <= room, "the row with five names (\(Int(five)) points) fits the minimum window's \(Int(room)) points, one line, no word broken "
                + "(four names: \(Int(four)); a name's line \(Int(lineHeight)) points high)")
        for place in StripTab.lenses.places {
            await C.show(place.id)
            await C.settle(500)
            let views = StripTab.lenses.places.compactMap { C.element("lensView.\($0.id)")?.axFrame }
            let oneLine = views.count == StripTab.lenses.places.count
                && views.allSatisfy { abs($0.midY - views[0].midY) < 1 && $0.height <= LensViewsRow.height + 0.5 && window.frame.insetBy(dx: -0.5, dy: -0.5).contains($0) }
                && zip(views, views.dropFirst()).allSatisfy { $0.maxX < $1.minX }
            C.check(oneLine, "on \(place.title) the row's \(StripTab.lenses.places.count) views are on one line, inside the window (\(views.map { "\(Int($0.width))×\(Int($0.height))" }))")
            C.check(C.isSelected("statistic.lenses") && C.isSelected("lensView.\(place.id)"), "on \(place.title) the tab 04 and the view are the ones lit")
            let given = cameraPanel - ScreenFit.chartPanelHeight
            C.check(abs(given - ScreenFit.lensViewsRowHeight) < 0.5,
                    "on \(place.title) the chart gives up only the row's height (\(String(format: "%.1f", given)) of \(String(format: "%.1f", ScreenFit.lensViewsRowHeight)) points; "
                    + "panel \(Int(ScreenFit.chartPanelHeight)), on Cameras \(Int(cameraPanel)))")
            let total = C.element("statistics.total")?.axFrame
            let rows = ListColumnLayout.lastVisibleRows
            C.check(total.map { window.frame.contains($0) } == true && (rows.shown >= 4 || rows.shown == rows.of),
                    "on \(place.title) only the list scrolls: the totals are inside the window and \(rows.shown) of \(rows.of) rows show")
        }
        // M34-00b: no axis label cut on Apertures or Stops down, on the sample.
        await AxisLabelChecks.sweep("on the sample")
        window.setFrame(before, display: true)
        await C.settle(300)
        await C.press("back")
        _ = await C.wait { !C.exists("back") }
    }
}
#endif
