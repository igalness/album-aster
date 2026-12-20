#if DEBUG
// Debug builds only.
import AppKit
import AsterCore
import SwiftUI

/// M30b-00: invented gear with names of chosen lengths, for the check and the renders of the
/// Take out today panel. A short camera, a camera with a long name, and four lenses on it whose
/// names are 10, 25, 45 and 70 characters long. Nothing in it is anyone's gear; every photo is
/// years old, so each is a pick when ticked alone.
enum GearNames {
    static let make = "ASTER OPTICAL"
    static let shortCamera = "AO-1"
    static let longCamera = "AO-7 Mark II Long Exposure Astro Edition with Vertical Battery Grip and Wi-Fi Kit"
    static let lenses = [
        "AO 27mm F2",
        "AO 17-50mm F2.8 DC OS HSM",
        "AO 150-600mm F5-6.3 DG OS HSM Sport Long Zoom",
        "AO 70-200mm F2.8 GM OSS II with 2x Teleconverter and Macro Extension 6",
    ]

    static func items(prefix: String = "names") -> [MediaItem] {
        assert(lenses.map(\.count) == [10, 25, 45, 70], "the invented lens names are 10, 25, 45 and 70 characters long")
        var items: [MediaItem] = []
        func add(_ model: String, lens: String?, count: Int, from year: Int) {
            for index in 0..<count {
                var item = MediaItem(sourceItemId: "\(prefix)-\(items.count)", kind: .photo)
                item.makeRaw = make
                item.modelRaw = model
                item.lens = lens
                item.focalLength = 35
                item.captureDate = String(format: "%04d-%02d-%02dT10:00:00", year + index % 4, 1 + index % 12, 1 + index % 27)
                item.fileFormat = "JPG"
                items.append(item)
            }
        }
        add(shortCamera, lens: nil, count: 40, from: 2016)
        for (index, lens) in lenses.enumerated() { add(longCamera, lens: lens, count: 120 + 60 * index, from: 2019) }
        return items
    }

    static var lensMarks: [GearMark] { lenses.map { GearMark(kind: .lens, name: $0) } }
}

/// The invented gear as a folder source, so the app shows it as a folder tile (the check only).
struct GearNamesFolderSource: LibrarySource {
    static let kind = FolderSource.kind
    let location: String
    var displayName: String { "Invented gear names" }

    func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
        let items = GearNames.items()
        for item in items { try emit(item) }
        return items.count
    }
}

/// M30b-00: the Take out today panel keeps its place and size, at the minimum window, whatever
/// the pick's name. For a camera pick and for lens picks with names 10, 25, 45 and 70 characters
/// long: the panel's frame equals its frame with a short name, the strip's ten buttons can all be
/// hit, Another is inside the window, and the pick is inside the panel. Ticks go to this isolated
/// run's own settings only, one at a time, and are taken off again.
@MainActor
enum PanelFitChecks {
    typealias C = InteractionCheck

    static func run(library: Library) async {
        guard let window = C.window else { return C.check(false, "a window for the panel checks") }
        while C.exists("back") {
            await C.key(.escape)
            await C.settle(300)
        }
        let tiles = { Set(C.elements().compactMap(\.axIdentifier).filter { $0.hasPrefix("tile.folder.") }) }
        let before = tiles()
        library.addGearNamesFolder()
        guard await C.wait(timeout: 30, { library.folders.last.map { $0.record != nil && $0.url?.lastPathComponent == "Invented gear names" } ?? false }),
              await C.wait(timeout: 10, { tiles().count > before.count }),
              let id = tiles().subtracting(before).first else { return C.check(false, "the invented gear names folder is read") }
        // The new tile may be below the window's edge: the window is made taller to click it,
        // then put at the minimum size for the checks.
        let frame = window.frame
        let screen = window.screen?.visibleFrame ?? frame
        window.setFrame(NSRect(x: screen.minX, y: screen.minY, width: max(frame.width, ContentView.minimumSize.width), height: screen.height), display: true)
        await C.settle(600)
        if let tile = C.element(id) { await C.click(tile, x: 0.96, y: 0.68) }
        defer { window.setFrame(frame, display: true) }
        guard await C.wait(timeout: 10, { C.exists("back") }) else { return C.check(false, "the invented gear names folder's statistics open") }
        window.setContentSize(ContentView.minimumSize)
        window.setFrameTopLeftPoint(NSPoint(x: screen.minX, y: screen.maxY))
        await C.settle(500)
        // The content under the title bar (the content view also runs under it).
        let content = window.contentLayoutRect.size
        C.check(abs(content.width - ContentView.minimumSize.width) < 1 && abs(content.height - ContentView.minimumSize.height) < 1,
                "the panel checks run at the minimum window (\(content))")
        await C.press("statistic.gear")
        guard await C.wait(timeout: 10, { C.exists("gear.row") && C.exists("gear.panel") }) else { return C.check(false, "My gear lists the invented gear") }
        await C.settle(300)

        func row(_ name: String) -> AXNode? {
            C.elements().first { $0.axIdentifier == "gear.row" && ($0.axLabel ?? "").localizedCaseInsensitiveContains(name) }
        }
        func ticked(_ name: String) -> Bool { row(name)?.axValue.map { $0.contains("ticked") && !$0.contains("not") } ?? false }
        func show(_ view: GearModel.ListView) async {
            PressChecks.press(C.element("gear.view.\(view.rawValue)"))
            _ = await C.wait(timeout: 3) { C.isSelected("gear.view.\(view.rawValue)") }
            await C.settle(300)
        }
        func panel() -> NSRect? { C.element("gear.panel")?.axFrame }
        /// Ticks `name` alone and waits for it to be the pick.
        func tick(_ name: String) async -> Bool {
            guard let node = row(name) else { C.check(false, "My gear lists \(name)"); return false }
            PressChecks.press(node)
            guard await C.wait(timeout: 3, { ticked(name) }),
                  await C.wait(timeout: 3, { (C.element("gear.pick")?.axLabel ?? "").localizedCaseInsensitiveContains(name) }) else {
                C.check(false, "ticking \(name) alone makes it the pick (\(C.element("gear.pick")?.axLabel ?? C.element("gear.message")?.axLabel ?? "-"))")
                return false
            }
            await C.settle(400)
            return true
        }
        func untick(_ name: String) async {
            PressChecks.press(row(name))
            _ = await C.wait(timeout: 3) { !ticked(name) }
            await C.settle(200)
        }

        // With nothing ticked: the panel's frame with its "no pick" line.
        await show(.cameras)
        let empty = panel()
        C.check(C.exists("gear.message") && empty != nil, "with nothing ticked the panel has its line (\(empty.map { "\($0)" } ?? "-"))")

        // The short camera's frame is the one every other pick must keep.
        let short = GearNames.shortCamera
        guard await tick(short), let reference = panel() else { return }
        C.check(empty.map { abs($0.minX - reference.minX) < 0.5 && abs($0.maxX - reference.maxX) < 0.5 && abs($0.minY - reference.minY) < 0.5
                    && abs($0.maxY - reference.maxY) < 0.5 } ?? false,
                "the panel's frame with a short name (\(short)) equals its frame with no pick: \(reference)")
        let fits = PickFit.shown
        await untick(short)

        let strip = StripTab.all.map { "statistic.\($0.id)" } + ["statistics.saved"]
        func checkPick(_ name: String, kind: String) {
            let what = "\(kind) pick \"\(name)\" (\(name.count) characters)"
            let frame = panel()
            C.check(frame.map { abs($0.minX - reference.minX) < 0.5 && abs($0.maxX - reference.maxX) < 0.5
                                 && abs($0.minY - reference.minY) < 0.5 && abs($0.maxY - reference.maxY) < 0.5 } ?? false,
                    "\(what): the panel's frame equals its frame with a short name (\(frame.map { "\($0)" } ?? "-"))")
            // Each of the strip's buttons (M32-02: seven and SAVED): inside the window, clear of the panel, and the element found at its middle.
            var missed: [String] = []
            for identifier in strip {
                guard let button = C.element(identifier), let buttonFrame = button.axFrame else { missed.append("\(identifier) not found"); continue }
                let middle = NSPoint(x: buttonFrame.midX, y: buttonFrame.midY)
                if !window.frame.contains(middle) { missed.append("\(identifier) outside the window"); continue }
                if let frame, frame.intersects(buttonFrame) { missed.append("\(identifier) under the panel"); continue }
                if !hits(identifier, at: middle) { missed.append("\(identifier) not hit at its middle (\(hitDescription(at: middle)))") }
            }
            C.check(missed.isEmpty, "\(what): the strip's \(strip.count) buttons can all be hit\(missed.isEmpty ? "" : ": " + missed.joined(separator: "; "))")
            let another = C.element("gear.another")?.axFrame
            C.check(another.map { window.frame.insetBy(dx: -0.5, dy: -0.5).contains($0) && (frame?.insetBy(dx: -0.5, dy: -0.5).contains($0) ?? false) } ?? false,
                    "\(what): Another is inside the window and the panel (\(another.map { "\($0)" } ?? "-"))")
            let pick = C.element("gear.pick")?.axFrame
            C.check(pick.map { frame?.insetBy(dx: -0.5, dy: -0.5).contains($0) ?? false } ?? false,
                    "\(what): the pick is inside the panel (\(pick.map { "\($0)" } ?? "-")), drawn with \(PickFit.shown.map(describe) ?? "-")")
        }

        let long = GearNames.longCamera
        if await tick(long) {
            checkPick(long, kind: "camera")
            await untick(long)
        }
        await show(.lenses)
        for lens in GearNames.lenses where await tick(lens) {
            checkPick(lens, kind: "lens")
            await untick(lens)
        }
        FileHandle.standardError.write(Data("  panel checks: the short name was drawn with \(fits.map(describe) ?? "-")\n".utf8))
        C.check(OwnedGearMemory(defaults: LaunchEnvironment.defaults).load().marks.isEmpty, "the panel checks leave nothing ticked")

        // Back to the grid as the checks after this one expect it, the invented folder taken away
        // again (from the isolated store; nothing on disk changes).
        await C.press("statistic.cameras")
        while C.exists("back") {
            await C.key(.escape)
            await C.settle(300)
        }
        if let invented = library.folders.last(where: { $0.url?.lastPathComponent == "Invented gear names" }) {
            library.removeFolder(invented.id)
        }
        _ = await C.wait(timeout: 10) { C.element(id) == nil }
        await C.settle(400)
    }

    static func describe(_ fit: PickFit) -> String {
        "a \(Int(fit.icon))-point icon and \(Int(fit.name))-point type\(fit.cuts ? ", the name cut" : "")"
    }

    /// The element an assistive app finds at `point` (screen coordinates), and its parents.
    static func hitChain(at point: NSPoint) -> [AXNode] {
        guard let content = C.window?.contentView, var node = content.accessibilityHitTest(point) as? NSObject else { return [] }
        var chain = [node]
        while chain.count < 12, node.responds(to: NSSelectorFromString("accessibilityParent")),
              let parent = node.value(forKey: "accessibilityParent") as? NSObject, parent !== node {
            chain.append(parent)
            node = parent
        }
        return chain
    }

    static func hits(_ identifier: String, at point: NSPoint) -> Bool {
        hitChain(at: point).contains { $0.axIdentifier == identifier }
    }

    static func hitDescription(at point: NSPoint) -> String {
        hitChain(at: point).prefix(3).map { $0.axIdentifier ?? $0.axRole ?? "\(type(of: $0))" }.joined(separator: " < ")
    }
}
#endif
