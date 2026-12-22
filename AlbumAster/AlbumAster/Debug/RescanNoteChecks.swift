#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M34-00a: invented photos as 1.4.0 read them: lenses, apertures and dates, and no maximum
/// aperture read, so Stops down asks for a rescan. Nobody's photos.
struct Before15FolderSource: LibrarySource {
    static let kind = FolderSource.kind
    let location: String
    let name: String
    var displayName: String { name }

    func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
        var count = 0
        try InventedApertures().scan { item in
            var item = item
            item.attributes = [:]
            try emit(item)
            count += 1
        }
        return count
    }
}

/// M34-00a: Stops down's rescan note on All sources, with three sources last scanned before 1.5.0,
/// part of the width and fit checks (`ControlWidthChecks`, so `check-clicks-and-keys.sh` and
/// `-onlyControlWidths`), and alone with `-onlyRescanNote`. One note names the three and has one
/// Rescan button; at the minimum window, and at the default 1280 × 820, the note is inside the
/// window and the list still shows at least four whole rows with the totals under it. The three
/// folders go into the isolated store only, and are taken away again; nothing is rescanned.
@MainActor
enum RescanNoteFitChecks {
    typealias C = InteractionCheck
    static let names = ["Invented archive", "Invented travel", "Invented family"]

    static func run(library: Library) async {
        guard let window = C.window, let screen = window.screen?.visibleFrame else { return C.check(false, "a window for the rescan note checks") }
        while C.exists("back") {
            await C.key(.escape)
            await C.settle(300)
        }
        let tiles = { Set(C.elements().compactMap(\.axIdentifier).filter { $0.hasPrefix("tile.") }) }
        let before = tiles()
        for name in names { library.addBefore15Folder(named: name) }
        /// Takes the three folders away again and waits until the grid is as it was, so the checks
        /// after this one find their tiles where they were (from the isolated store; nothing on disk).
        func removeFolders() async {
            for name in names {
                if let folder = library.folders.last(where: { $0.url?.lastPathComponent == name }) { library.removeFolder(folder.id) }
            }
            _ = await C.wait(timeout: 10) { !library.folders.contains { names.contains($0.url?.lastPathComponent ?? "") } && tiles() == before }
            await C.settle(400)
        }
        guard await C.wait(timeout: 30, { names.allSatisfy { name in library.folders.contains { $0.url?.lastPathComponent == name && $0.record != nil } } }) else {
            await removeFolders()
            return C.check(false, "the three folders read as 1.4.0 read them are in the store")
        }
        await C.settle(500)
        guard let all = C.element("tile.all") else { await removeFolders(); return C.check(false, "an All sources tile") }
        await C.click(all, x: 0.96, y: 0.68)
        guard await C.wait(timeout: 10, { C.exists("back") }) else { await removeFolders(); return C.check(false, "All sources opens") }
        await C.show("stopsDown")
        let frameBefore = window.frame
        defer { window.setFrame(frameBefore, display: true) }

        for (label, size) in [("at the minimum window", ContentView.minimumSize), ("at 1280 × 820", ContentView.defaultSize)] {
            window.setContentSize(size)
            window.setFrameTopLeftPoint(NSPoint(x: screen.minX, y: screen.maxY))
            await C.settle(700)
            _ = await C.wait(timeout: 5) { C.exists("statistics.rescanForMaximums") }
            let buttons = C.elements().filter { $0.axIdentifier == "statistics.rescanForMaximums" }
            let note = buttons.first?.axFrame
            let text = C.elements().first { ($0.axLabel ?? $0.axValue ?? "").contains("Rescan to read each lens") }
            let named = (text?.axLabel ?? text?.axValue ?? "")
            C.check(buttons.count == 1 && note.map { window.frame.insetBy(dx: -0.5, dy: -0.5).contains($0) } == true,
                    "\(label) on All sources, Stops down has one rescan note with one Rescan button, inside the window (\(buttons.count) buttons)")
            C.check(names.allSatisfy { named.contains($0) }, "\(label) the note names the three sources (\"\(named)\")")
            let total = C.element("statistics.total")?.axFrame
            let rows = ListColumnLayout.lastVisibleRows
            C.check(total.map { window.frame.contains($0) } == true && (rows.shown >= 4 || rows.shown == rows.of),
                    "\(label) with the note showing the list shows \(rows.shown) whole rows of \(rows.of), the totals inside the window")
        }

        // M34-00b: the axis labels, with the far ends these sources have ("6 and more", "≥ f/32").
        await AxisLabelChecks.sweep("on All sources")

        // Back to the grid as the checks after this one expect it, the three folders taken away.
        await C.press("statistic.cameras")
        while C.exists("back") {
            await C.key(.escape)
            await C.settle(300)
        }
        await removeFolders()
        C.check(tiles() == before, "the rescan note checks leave the grid as they found it")
    }
}
#endif

#if DEBUG
/// M34-00b: no axis label of Apertures or Stops down is cut, at any window size: at every window
/// width from the minimum to 2,000 points in steps of 40 (and 1280), at the minimum height and at
/// 820, each label drawn under the bars is inside the chart's frame. Part of the width checks.
@MainActor
enum AxisLabelChecks {
    typealias C = InteractionCheck

    static func sweep(_ on: String) async {
        guard let window = C.window, let screen = window.screen?.visibleFrame else { return C.check(false, "a window for the axis label checks") }
        let before = window.frame
        defer { window.setFrame(before, display: true) }
        let widths = Array(stride(from: Int(ContentView.minimumSize.width), through: 2000, by: 40)) + [1280]
        for id in ["apertures", "stopsDown"] {
            await C.show(id)
            await C.settle(500)
            var cut: [String] = []
            var compared = 0
            var labelled = Set<String>()
            for height in [ContentView.minimumSize.height, ContentView.defaultSize.height] {
                for width in widths {
                    AxisLabelFit.labels = [:]
                    window.setContentSize(CGSize(width: CGFloat(width), height: height))
                    window.setFrameTopLeftPoint(NSPoint(x: screen.minX, y: screen.maxY))
                    await C.settle(40)
                    _ = await C.wait(timeout: 1) { !AxisLabelFit.labels.isEmpty }
                    await C.settle(60)
                    let chart = AxisLabelFit.chart.insetBy(dx: -0.5, dy: -0.5)
                    for (key, frame) in AxisLabelFit.labels where !frame.isEmpty {
                        compared += 1
                        labelled.insert(key)
                        if !chart.contains(frame) {
                            cut.append("\(key) at \(width) × \(Int(height)): label \(Int(frame.minX))…\(Int(frame.maxX)), chart \(Int(chart.minX))…\(Int(chart.maxX))")
                        }
                    }
                }
            }
            C.check(cut.isEmpty && compared > 0,
                    "\(on), \(id): no axis label is cut at \(widths.count * 2) window sizes (\(compared) labels compared, keys \(labelled.sorted()))"
                    + (cut.isEmpty ? "" : ": " + cut.prefix(6).joined(separator: "; ") + (cut.count > 6 ? " and \(cut.count - 6) more" : "")))
        }
    }
}
#endif
