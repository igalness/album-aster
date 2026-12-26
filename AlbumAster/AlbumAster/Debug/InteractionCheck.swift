#if DEBUG
// Debug builds only.
import AppKit
import ApplicationServices
import AsterCore

/// M17: clicks and keys checked on the real window, without XCUI
/// (`-isolated -checkClicksAndKeys`), for when UI tests cannot run on this Mac.
/// Mouse and key events are made here and sent to the app's own window, and
/// elements are found through the app's own accessibility tree, so nothing
/// needs a permission. Prints each check, then PASS or FAIL, and quits.
///
/// SwiftUI builds its accessibility tree only once an assistive app says it is
/// there (AXEnhancedUserInterface), and its nodes answer the NSAccessibility
/// methods without declaring the protocol, so they are read by key-value coding.
typealias AXNode = NSObject

extension NSObject {
    private func ax<T>(_ key: String) -> T? {
        responds(to: NSSelectorFromString(key)) ? value(forKey: key) as? T : nil
    }
    var axChildren: [NSObject] { (ax("accessibilityChildren") as [Any]?)?.compactMap { $0 as? NSObject } ?? [] }
    var axIdentifier: String? { ax("accessibilityIdentifier") }
    var axRole: String? { ax("accessibilityRole") }
    var axLabel: String? { ax("accessibilityLabel") }
    var axValue: String? { ax("accessibilityValue") }
    var axFrame: NSRect? { (ax("accessibilityFrame") as NSValue?)?.rectValue }
    var axSelected: Bool {
        if responds(to: NSSelectorFromString("accessibilityAttributeValue:")),
           let selected = accessibilityAttributeValue(.selected) as? Bool { return selected }
        return responds(to: NSSelectorFromString("isAccessibilitySelected")) && (value(forKey: "accessibilitySelected") as? Bool ?? false)
    }
}

@MainActor
enum InteractionCheck {
    private static var failures: [String] = []

    static var failuresSoFar: [String] { failures }

    static func check(_ ok: Bool, _ what: String) {
        FileHandle.standardError.write(Data("  \(ok ? "ok  " : "FAIL") \(what)\n".utf8))
        if !ok { failures.append(what) }
    }

    static func run(library: Library) async -> [String] {
        guard AXIsProcessTrusted() else {
            check(false, "posting mouse events is allowed (start this from a terminal with Accessibility access)")
            return failures
        }
        NSApp.activate()
        guard await wait(timeout: 10, { window != nil }), let window else {
            check(false, "a window")
            return failures
        }
        window.makeKeyAndOrderFront(nil)
        // The app cannot make itself active; scripts/check-clicks-and-keys.sh opens it, which does.
        // Nothing is clicked until it is: a click goes to whatever window is in front.
        FileHandle.standardError.write(Data("checkClicksAndKeys: waiting to be made active\n".utf8))
        guard await wait(timeout: 30, { NSApp.isActive && window.isKeyWindow }) else {
            check(false, "the window is active")
            return failures
        }
        // As an assistive app would: SwiftUI then builds its accessibility tree.
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        library.addSample()
        library.addInventedFolder(named: "Invented trips")
        await library.waitForScans()
        // M11-01: the sample's first scan may open its statistics by itself.
        if await wait(timeout: 3, { exists("back") }) { await press("back") }
        check(await wait { exists("tile.folder.1") && !exists("back") }, "the sources grid shows the folder")
        // M26-00a: `-onlyControlWidths` runs the control width check alone.
        if CommandLine.arguments.contains("-onlyControlWidths") {
            await ControlWidthChecks.run(library: library)
            return failures
        }
        // M30b-00: `-onlyPanelFit` runs the Take out today panel's part of the width checks alone.
        if CommandLine.arguments.contains("-onlyPanelFit") {
            await PanelFitChecks.run(library: library)
            return failures
        }
        // M34-00a: `-onlyRescanNote` runs the rescan note's part of the width and fit checks alone.
        if CommandLine.arguments.contains("-onlyRescanNote") {
            await RescanNoteFitChecks.run(library: library)
            return failures
        }
        // M32-02: `-onlyLensesRow` runs the row of views' part of the width checks alone.
        if CommandLine.arguments.contains("-onlyLensesRow") {
            await LensesRowChecks.run()
            return failures
        }
        // M30-00c: `-onlyStripSteps` compares the strip's step by arithmetic with `ViewThatFits`'s.
        if CommandLine.arguments.contains("-onlyStripSteps") {
            await StripStepCheck.run()
            return failures
        }
        // M29-00c: `-onlyPressChecks` runs the accessibility press checks alone.
        if CommandLine.arguments.contains("-onlyPressChecks") {
            await PressChecks.run(library: library)
            return failures
        }
        await SourcesChecks.run(library: library)
        await StatisticsChecks.run(library: library)
        await SplitChecks.run()
        await ControlWidthChecks.run(library: library)
        await PressChecks.run(library: library)
        await CarriedOverChecks.lensPicker()
        await CarriedOverChecks.dropFolder(library: library)
        await CarriedOverChecks.setCustomAccent()
        await SourcesChecks.photosWithoutAccess(library: library)
        return failures
    }

    // MARK: the window

    static var window: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.contentView != nil && $0.className.contains("AppKitWindow") }
            ?? NSApp.windows.first { $0.isVisible && $0.canBecomeKey }
    }

    /// Waits up to `timeout` seconds for `condition`, checking every 50 ms.
    static func wait(timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    /// Lets the window settle for `milliseconds`.
    static func settle(_ milliseconds: Int = 300) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    // MARK: accessibility, read in process

    /// Every accessibility element in the window, depth first.
    static func elements() -> [AXNode] {
        // The main window first, then popovers and sheets.
        let roots = ([window] + NSApp.windows.filter { $0.isVisible && $0 != window }).compactMap { $0?.contentView }
        guard !roots.isEmpty else { return [] }
        var found: [AXNode] = []
        var queue: [AXNode] = roots.reversed()
        var seen = Set<ObjectIdentifier>()
        while let next = queue.popLast() {
            guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
            found.append(next)
            for child in (next.axChildren).reversed() { queue.append(child) }
        }
        return found
    }

    static func element(_ identifier: String, in parent: AXNode? = nil) -> AXNode? {
        (parent.map(descendants) ?? elements()).first { $0.axIdentifier == identifier }
    }

    static func descendants(_ parent: AXNode) -> [AXNode] {
        var found: [AXNode] = []
        var queue = parent.axChildren
        while let next = queue.popLast() {
            found.append(next)
            queue += next.axChildren
        }
        return found
    }

    /// A button inside `parent` with the label `label`.
    static func button(_ label: String, in parent: AXNode) -> AXNode? {
        descendants(parent).first { $0.axRole == NSAccessibility.Role.button.rawValue && $0.axLabel?.lowercased() == label.lowercased() }
    }

    static func exists(_ identifier: String) -> Bool { element(identifier) != nil }

    /// Every element in the visible windows whose class name contains `name` (popovers).
    static func descendants(ofWindowsNamed name: String) -> [AXNode] {
        NSApp.windows.filter { $0.isVisible && $0.className.contains(name) }.compactMap(\.contentView).flatMap { [$0] + descendants($0) }
    }

    /// Some element's label or value contains `text`.
    static func containsText(_ text: String) -> Bool {
        elements().contains { ($0.axLabel ?? "").localizedCaseInsensitiveContains(text) || ($0.axValue ?? "").localizedCaseInsensitiveContains(text) }
    }

    static func isSelected(_ identifier: String) -> Bool { element(identifier)?.axSelected ?? false }

    /// M32-02: shows a statistic as a hand would: its tab on the strip, then, on 04 Lenses, its
    /// view on the row under the strip. By clicks.
    static func show(_ id: String) async {
        guard let place = StripPlace.all.first(where: { $0.id == id }) else { return }
        let tab = StripTab.tab(of: place)
        if !isSelected("statistic.\(tab.id)") {
            await press("statistic.\(tab.id)")
            _ = await wait(timeout: 3) { isSelected("statistic.\(tab.id)") }
        }
        if tab.hasViews, !isSelected("lensView.\(id)") {
            await press("lensView.\(id)")
            _ = await wait(timeout: 3) { isSelected("lensView.\(id)") }
        }
    }

    /// M32-02: the place showing, by its id: a tab's, or on 04 Lenses its view's.
    static func placeShowing() -> String? {
        guard let tab = StripTab.all.first(where: { isSelected("statistic.\($0.id)") }) else { return nil }
        guard tab.hasViews else { return tab.places[0].id }
        return tab.places.first { isSelected("lensView.\($0.id)") }?.id
    }

    /// Whether an element is enabled, as VoiceOver reads it.
    static func isEnabled(_ node: AXNode) -> Bool {
        if node.responds(to: NSSelectorFromString("isAccessibilityEnabled")), let enabled = node.value(forKey: "accessibilityEnabled") as? Bool { return enabled }
        if node.responds(to: NSSelectorFromString("accessibilityAttributeValue:")), let enabled = node.accessibilityAttributeValue(.enabled) as? Bool { return enabled }
        return true
    }

    // MARK: events

    /// A click at `point` in screen coordinates, as the mouse makes it.
    /// A click at `point` in screen coordinates, made by posting real mouse events
    /// (allowed when the binary is started from a trusted terminal): SwiftUI's
    /// gestures ignore NSEvents made in the app, though its buttons take them.
    static func click(_ point: NSPoint) async {
        guard let screen = NSScreen.screens.first, let window else { return }
        await regainFront()
        // Only ever a click on one of this app's own windows (the main one, a popover, a sheet), in front.
        let front = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        guard NSApp.isActive, NSApp.windows.contains(where: { $0.windowNumber == front && $0.isVisible }) else {
            let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
            let other = NSApp.windows.first { $0.windowNumber == number }
            return check(false, "the window is in front where the click goes (\(point); active \(NSApp.isActive), window \(window.frame), in front: \(other.map { "\($0.className) \($0.frame)" } ?? "another app's window \(number)"))")
        }
        // Quartz puts the origin at the top left of the main screen.
        let global = CGPoint(x: point.x, y: screen.frame.maxY - point.y)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: global, mouseButton: .left)?.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(80))
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: global, mouseButton: .left)?.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(70))
        }
        await settle(200)
    }

    /// M19: another app can come to the front mid-run (on this Mac, the app the session
    /// runs in). The app cannot take the front back itself, so it asks the script, which
    /// opens it again, and waits; nothing is clicked or typed until it is in front.
    static func regainFront() async {
        guard !NSApp.isActive else { return }
        FileHandle.standardError.write(Data("checkClicksAndKeys: waiting to be made active\n".utf8))
        _ = await wait(timeout: 15) { NSApp.isActive && window?.isKeyWindow == true }
        await settle(300)
    }

    /// A press at `start`, a drag to `end` in steps, and a release there.
    static func drag(from start: NSPoint, to end: NSPoint) async {
        guard let screen = NSScreen.screens.first, let window else { return }
        await regainFront()
        guard NSApp.isActive, NSWindow.windowNumber(at: start, belowWindowWithWindowNumber: 0) == window.windowNumber,
              NSWindow.windowNumber(at: end, belowWindowWithWindowNumber: 0) == window.windowNumber else {
            return check(false, "the window is in front where the drag goes")
        }
        func global(_ point: NSPoint) -> CGPoint { CGPoint(x: point.x, y: screen.frame.maxY - point.y) }
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: global(start), mouseButton: .left)?.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(100))
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: global(start), mouseButton: .left)?.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(150))
        for step in 1...20 {
            let t = CGFloat(step) / 20
            let point = NSPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: global(point), mouseButton: .left)?.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(30))
        }
        try? await Task.sleep(for: .milliseconds(200))
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: global(end), mouseButton: .left)?.post(tap: .cghidEventTap)
        await settle(500)
    }

    /// A click in the middle of an element, or at `x`, `y` (0 to 1, from its top left).
    static func click(_ element: AXNode?, x: CGFloat = 0.5, y: CGFloat = 0.5) async {
        guard let frame = element?.axFrame else { return check(false, "nothing to click") }
        await click(NSPoint(x: frame.minX + frame.width * x, y: frame.maxY - frame.height * y))
    }

    static func press(_ identifier: String) async { await click(element(identifier)) }

    enum Key {
        case left, right, up, down, `return`, escape, character(String)

        var code: UInt16 {
            switch self {
            case .left: 123
            case .right: 124
            case .down: 125
            case .up: 126
            case .return: 36
            case .escape: 53
            case .character(let c): Self.codes[c.lowercased()] ?? 0
            }
        }

        var characters: String {
            switch self {
            case .left: String(UnicodeScalar(NSLeftArrowFunctionKey)!)
            case .right: String(UnicodeScalar(NSRightArrowFunctionKey)!)
            case .down: String(UnicodeScalar(NSDownArrowFunctionKey)!)
            case .up: String(UnicodeScalar(NSUpArrowFunctionKey)!)
            case .return: "\r"
            case .escape: "\u{1b}"
            case .character(let c): c
            }
        }

        var isArrow: Bool { [123, 124, 125, 126].contains(code) }

        /// ANSI key codes for the characters the shortcuts use.
        private static let codes: [String: UInt16] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
            "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
            "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
            "k": 40, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
        ]
    }

    /// A key press, as the keyboard makes it: real key events, posted only while
    /// this app is active, so they can only ever reach this app.
    static func key(_ key: Key, _ modifiers: NSEvent.ModifierFlags = []) async {
        await regainFront()
        guard NSApp.isActive else { return check(false, "the app is active for a key press") }
        var flags = CGEventFlags()
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if key.isArrow { flags.formUnion([.maskNumericPad, .maskSecondaryFn]) }
        // The modifier keys go down first and come up last, as on a keyboard.
        let source = CGEventSource(stateID: .hidSystemState)
        var held = CGEventFlags()
        let modifierKeys: [(CGEventFlags, CGKeyCode)] = [(.maskCommand, 55), (.maskShift, 56), (.maskAlternate, 58)]
        for (flag, code) in modifierKeys where flags.contains(flag) {
            held.insert(flag)
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true)
            event?.flags = held
            event?.post(tap: .cghidEventTap)
        }
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key.code, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(40))
        }
        for (flag, code) in modifierKeys.reversed() where flags.contains(flag) {
            held.remove(flag)
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
            event?.flags = held
            event?.post(tap: .cghidEventTap)
        }
        await settle(200)
    }
}

/// M19-04 on the sample: Split by on Cameras shows the legend and bars, None brings
/// the 1.1.0 chart back; on Brands with the pie, a split draws bars and None the pie
/// again; Escape closes the list before the screen goes back; Focal lengths has none.
@MainActor
enum SplitChecks {
    typealias C = InteractionCheck

    /// Opens the Split by list and picks `option` ("split.lensName", "split.none").
    static func pick(_ option: String) async {
        await C.press("statistics.split")
        guard await C.wait(timeout: 3, { C.descendants(ofWindowsNamed: "Popover").contains { $0.axIdentifier == option } }),
              let item = C.descendants(ofWindowsNamed: "Popover").first(where: { $0.axIdentifier == option }) else {
            return C.check(false, "the Split by list offers \(option)")
        }
        await C.click(item)
        _ = await C.wait { C.descendants(ofWindowsNamed: "Popover").isEmpty }
        await C.settle(400)
    }

    static var splitLabel: String { C.element("statistics.split").flatMap { $0.axLabel } ?? "" }

    static func run() async {
        guard let sample = C.element("tile.sample") else { return C.check(false, "a sample tile for the split") }
        await C.click(sample, x: 0.96, y: 0.68)
        guard await C.wait({ C.exists("back") }) else { return C.check(false, "the sample's statistics open") }
        await C.settle(400)
        await C.key(.character("2"), .command)
        _ = await C.wait(timeout: 2) { C.isSelected("statistic.cameras") }
        C.check(C.exists("statistics.split") && !C.exists("statistics.legend"), "Cameras has Split by, and no legend with no split")
        await pick("split.lensName")
        C.check(await C.wait { C.exists("statistics.legend") }, "Split by Lens: the legend shows")
        // M20-05: VoiceOver reads the control and its current choice.
        let splitValue = C.element("statistics.split").flatMap { $0.axValue } ?? ""
        C.check(splitLabel == "Split by" && splitValue == "Lens", "the control reads Split by, Lens (\(splitLabel), \(splitValue))")
        // M20-00b: Cameras by Lens takes each bar's own: the legend names ranks, then the leftovers.
        C.check(C.containsText("Most used") && C.containsText("Unknown lens"), "the legend names Most used and Unknown lens")
        C.check(C.containsText("Bar chart of photos by camera, split by lens"), "the bars are split by lens")
        // M20-05: each bar reads its total, then its segments largest first by name.
        let spoken = C.elements().compactMap(\.axLabel).first { $0.hasPrefix("X-T3, 650 photos.") } ?? ""
        C.check(spoken.contains("XF18-55mmF2.8-4 R LM OIS, ") && spoken.hasSuffix("."), "VoiceOver reads a bar and its segments (\(spoken))")
        C.check(C.element("chart.pie").map { !C.isEnabled($0) } ?? false, "with a split, Pie is disabled")
        // Escape closes the open list first; the screen stays.
        await C.press("statistics.split")
        _ = await C.wait(timeout: 3) { !C.descendants(ofWindowsNamed: "Popover").isEmpty }
        await C.key(.escape)
        C.check(await C.wait { C.descendants(ofWindowsNamed: "Popover").isEmpty } && C.exists("back"), "Escape closes the Split by list, and the screen stays")
        await pick("split.none")
        C.check(await C.wait { !C.exists("statistics.legend") && !C.containsText(", split by lens") }, "None: the legend goes, the 1.1.0 chart is back")
        C.check(C.element("chart.pie").map(C.isEnabled) ?? false, "None: Pie is enabled again")

        // Brands with the pie: a split draws bars, None draws the pie again.
        await C.key(.character("1"), .command)
        _ = await C.wait(timeout: 2) { C.isSelected("statistic.brands") }
        if !C.isSelected("chart.pie") { await C.press("chart.pie") }
        C.check(await C.wait { C.isSelected("chart.pie") && C.containsText("Donut chart") }, "Brands shows the pie")
        await pick("split.country")
        C.check(await C.wait { C.isSelected("chart.bar") && C.containsText("Bar chart") && C.exists("statistics.legend") },
                "a split on the pie draws bars with the legend")
        await pick("split.none")
        C.check(await C.wait { C.isSelected("chart.pie") && C.containsText("Donut chart") }, "None draws the pie again")

        // M20-03: View › Split By, on the real window.
        await C.key(.character("2"), .command)
        _ = await C.wait(timeout: 2) { C.isSelected("statistic.cameras") }
        C.check(splitMenuTitles() == ["None", "Lens", "Country", "Focal range", "Stops down"], "View › Split By lists None, Lens, Country, Focal range, Stops down on Cameras (\(splitMenuTitles()))")
        C.check(splitMenuEnabled() && ticked() == "None", "View › Split By is enabled, None ticked (\(ticked() ?? "-"))")
        chooseInMenu("Lens")
        C.check(await C.wait { C.exists("statistics.legend") && C.containsText("split by lens") }, "View › Split By › Lens splits the chart")
        C.check(await C.wait(timeout: 2) { ticked() == "Lens" }, "View › Split By ticks Lens (\(ticked() ?? "-"))")
        chooseInMenu("None")
        C.check(await C.wait { !C.exists("statistics.legend") }, "View › Split By › None removes the split")
        C.check(splitMenuKeys().isEmpty, "View › Split By has no key equivalents \(splitMenuKeys())")

        // Focal lengths has no Split by.
        await C.show("focalLengths")
        C.check(!C.exists("statistics.split"), "Focal lengths has no Split by control")
        C.check(!splitMenuEnabled(), "View › Split By is disabled on Focal lengths")
        await C.press("back")
        _ = await C.wait { !C.exists("back") }
        await C.settle(400)
        C.check(!splitMenuEnabled(), "View › Split By is disabled on the grid")
    }

    /// M20-03: the View menu's Split By submenu, brought up to date as opening it would.
    static func splitMenu() -> NSMenuItem? {
        StatisticsChecks.refreshViewMenu()
        let item = StatisticsChecks.menuItem("Split By")
        if let submenu = item?.submenu {
            submenu.delegate?.menuNeedsUpdate?(submenu)
            submenu.update()
        }
        return item
    }
    /// Usable: AppKit keeps an item with a submenu enabled, so it counts as disabled when every item in it is.
    static func splitMenuEnabled() -> Bool {
        guard let item = splitMenu(), item.isEnabled else { return false }
        return item.submenu?.items.contains(where: \.isEnabled) ?? false
    }
    static func splitMenuTitles() -> [String] { (splitMenu()?.submenu?.items ?? []).map(\.title) }
    static func splitMenuKeys() -> [String] { (splitMenu()?.submenu?.items ?? []).map(\.keyEquivalent).filter { !$0.isEmpty } }
    static func ticked() -> String? { splitMenu()?.submenu?.items.first { $0.state == .on }?.title }
    static func chooseInMenu(_ title: String) {
        guard let menu = splitMenu()?.submenu, let index = menu.items.firstIndex(where: { $0.title == title }) else {
            return C.check(false, "View › Split By has \(title)")
        }
        menu.performActionForItem(at: index)
    }
}

/// M26-00a: the chart panel's controls never wrap or shrink. At the minimum window, for
/// every statistic and every split it allows, with the pointer off the chart and over the
/// list row with the longest name, Split by, Share image and each choice of the switch are
/// as wide as at a wide window, and inside the window.
@MainActor
enum ControlWidthChecks {
    typealias C = InteractionCheck
    static let controls = ["statistics.split", "statistics.shareImage", "chart.pie", "chart.bar", "chart.overTime"]

    /// The pointer moved to `point`, as the mouse moves it; only while the app is in front.
    static func move(to point: NSPoint) async {
        guard let screen = NSScreen.screens.first else { return }
        await C.regainFront()
        guard NSApp.isActive else { return C.check(false, "the app is active for a pointer move") }
        let global = CGPoint(x: point.x, y: screen.frame.maxY - point.y)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: global, mouseButton: .left)?.post(tap: .cghidEventTap)
        await C.settle(250)
    }

    static func centre(_ frame: NSRect) -> NSPoint { NSPoint(x: frame.midX, y: frame.midY) }

    /// The list's rows: a row is one element (its children combined), as wide as the list
    /// column (430 points, less a scroll bar), at its left, its words (in its value) ending in
    /// its share.
    /// They carry no identifier of their own, as a row takes its second line's
    /// ("statistics.span", "statistics.mostly"), which the UI tests count.
    static func listRows() -> [AXNode] {
        guard let window = C.window?.frame else { return [] }
        return C.elements().filter { node in
            guard let frame = node.axFrame, let label = node.axLabel ?? node.axValue else { return false }
            return abs(frame.minX - (window.minX + 36)) < 2 && (400...431).contains(frame.width) && (30...90).contains(frame.height)
                // A lens's row, a button since M36, says "15 percent" in its label.
                && (label.contains("%") || label.contains(" percent"))
        }
    }

    /// Every state: the statistic, the split ("None" for none) and whether a row is hovered.
    struct State: Hashable, CustomStringConvertible {
        let statistic: String, split: String, hovered: Bool
        var description: String { "\(statistic) by \(split)\(hovered ? ", a row hovered" : "")" }
    }

    /// The controls' widths in every state at the window's present size, and the hovered
    /// states whose readout was drawn.
    static func measure(waitingForTheLine wait: TimeInterval) async -> (widths: [State: [String: CGFloat]], readouts: Set<State>) {
        var widths: [State: [String: CGFloat]] = [:]
        var readouts: Set<State> = []
        for statistic in Statistic.standard {
            await C.show(statistic.id)
            for split in [nil] + statistic.splits {
                if !statistic.splits.isEmpty { SplitChecks.chooseInMenu(split?.name ?? "None") }
                await C.settle(400)
                for hovered in [false, true] {
                    if hovered {
                        // The row with the longest name of the first four, which are always in view.
                        let rows = listRows().sorted { ($0.axFrame?.maxY ?? 0) > ($1.axFrame?.maxY ?? 0) }.prefix(4)
                        guard let row = rows.max(by: { ($0.axValue ?? $0.axLabel ?? "").count < ($1.axValue ?? $1.axLabel ?? "").count }), let frame = row.axFrame else {
                            C.check(false, "\(statistic.id) has a list row to hover"); continue
                        }
                        await move(to: centre(frame))
                        // A second, small move inside the row, as a hand makes: SwiftUI can miss
                        // the entry when the pointer lands in one jump.
                        await move(to: NSPoint(x: frame.midX + 8, y: frame.midY + 1))
                    } else if let back = C.element("back")?.axFrame {
                        await move(to: centre(back))
                    }
                    let state = State(statistic: statistic.id, split: split?.name ?? "None", hovered: hovered)
                    if hovered, await C.wait(timeout: wait, { C.exists("statistics.readoutCount") }) { readouts.insert(state) }
                    var found: [String: CGFloat] = [:]
                    for id in controls { if let frame = C.element(id)?.axFrame { found[id] = frame.width } }
                    widths[state] = found
                }
            }
            if !statistic.splits.isEmpty { SplitChecks.chooseInMenu("None") }
        }
        return (widths, readouts)
    }

    /// The controls' frames inside the window.
    static func insideTheWindow() -> Bool {
        guard let window = C.window?.frame else { return false }
        return controls.compactMap { C.element($0)?.axFrame }.allSatisfy { window.insetBy(dx: -0.5, dy: -0.5).contains($0) }
    }

    static func run(library: Library) async {
        guard let window = C.window else { return C.check(false, "a window for the control widths") }
        let before = window.frame
        await StatisticsChecks.openSample()
        let screen = window.screen?.visibleFrame ?? before
        window.setFrame(NSRect(x: screen.minX, y: screen.maxY - min(screen.height, 1000), width: min(screen.width, 1900), height: min(screen.height, 1000)),
                        display: true)
        await C.settle(500)
        let (wide, wideReadouts) = await measure(waitingForTheLine: 2.5)
        let hoveredStates = wide.keys.filter(\.hovered)
        let missing = hoveredStates.filter { !wideReadouts.contains($0) }
        C.check(missing.isEmpty, "at a wide window hovering a row draws its name, count and share (\(hoveredStates.count - missing.count) of \(hoveredStates.count))"
                + (missing.isEmpty ? "" : "; not in \(missing)"))
        window.setContentSize(ContentView.minimumSize)
        window.setFrameTopLeftPoint(NSPoint(x: screen.minX, y: screen.maxY))
        await C.settle(500)
        C.check(abs((window.contentView?.frame.width ?? 0) - ContentView.minimumSize.width) < 1, "the window is at its minimum width (\(window.contentView?.frame.width ?? 0))")
        // M28-04: the strip's names and SAVED on one line, in order, inside the window (M32-02: seven).
        let strip = StripTab.all.compactMap { C.element("statistic.\($0.id)")?.axFrame }
        let saved = C.element("statistics.saved")?.axFrame
        let oneLine = strip.count == StripTab.all.count && strip.allSatisfy { abs($0.midY - strip[0].midY) < 1 && $0.height <= 46 }
            && zip(strip, strip.dropFirst()).allSatisfy { $0.maxX < $1.minX }
        C.check(oneLine && saved.map { $0.minX > strip.last!.maxX && $0.maxX <= window.frame.maxX + 0.5 } == true,
                "at the minimum window the strip's seven names and SAVED are on one line (step \(StripFit.drawnStep): "
                + "spacing \(Int(StripPlace.steps[StripFit.drawnStep].spacing))"
                + (StripPlace.steps[StripFit.drawnStep].short ? ", \"Gear\")" : ")"))
        // M29-00d: My gear's switch, Mine, Cameras and Lenses, on one line, none wrapped, inside the list column.
        await C.press("statistic.gear")
        _ = await C.wait(timeout: 5) { C.exists("gear.view.cameras") }
        await C.settle(300)
        let choices = GearModel.ListView.allCases.compactMap { C.element("gear.view.\($0.rawValue)")?.axFrame }
        let headline = C.element("gear.headline")?.axFrame
        C.check(choices.count == 3 && choices.allSatisfy { abs($0.midY - choices[0].midY) < 1 && $0.height <= 46 }
                    && zip(choices, choices.dropFirst()).allSatisfy { $0.maxX <= $1.minX + 1 }
                    && headline.map { choices.last!.maxX <= $0.minX + 430 } == true,
                "at the minimum window My gear's three choices are on one line (\(choices.map { "\(Int($0.width))×\(Int($0.height))" }))")
        await C.press("statistic.cameras")
        await C.settle(300)
        // At the minimum window the line is mostly not drawn, so it is waited for less.
        let (narrow, narrowReadouts) = await measure(waitingForTheLine: 0.8)
        FileHandle.standardError.write(Data(("  at the minimum window the hover line is drawn in \(narrowReadouts.count) of \(hoveredStates.count) hovered states "
            + "(\(narrowReadouts.map(\.description).sorted()))\n").utf8))
        var wrong: [String] = []
        for (state, widths) in narrow.sorted(by: { $0.key.description < $1.key.description }) {
            guard let wideWidths = wide[state] else { wrong.append("\(state): not measured wide"); continue }
            if widths.keys.sorted() != wideWidths.keys.sorted() { wrong.append("\(state): controls \(widths.keys.sorted()) against \(wideWidths.keys.sorted())") }
            for (id, width) in widths where abs(width - (wideWidths[id] ?? 0)) > 0.5 {
                wrong.append("\(state): \(id) \(Int(width)) wide, \(Int(wideWidths[id] ?? 0)) at a wide window")
            }
        }
        C.check(narrow.count == wide.count && narrow.count >= 36, "every statistic and split measured at both sizes (\(narrow.count) states)")
        C.check(wrong.isEmpty, "at the minimum window every control is as wide as at a wide window\(wrong.isEmpty ? "" : ": " + wrong.prefix(6).joined(separator: "; "))")
        // The longest split name at the minimum window: still inside it.
        await C.press("statistic.cameras")
        SplitChecks.chooseInMenu("Focal range")
        await C.settle(400)
        C.check(insideTheWindow(),
                "Cameras by Focal range: the controls are inside the window at its minimum width")
        let widest = narrow.filter { !$0.key.hovered }.map { state in
            (state.key, controls.compactMap { state.value[$0] }.reduce(0, +))
        }.max { $0.1 < $1.1 }
        FileHandle.standardError.write(Data("  controls at the minimum window: widest \(widest.map { "\($0.0), \(Int($0.1)) pt" } ?? "-")\n".utf8))
        SplitChecks.chooseInMenu("None")
        window.setFrame(before, display: true)
        await C.settle(400)
        await C.press("back")
        _ = await C.wait { !C.exists("back") }
        // M32-02: the row of views under the strip at the minimum window.
        await LensesRowChecks.run()
        // M30b-00: the Take out today panel at the minimum window, whatever the pick's name.
        await PanelFitChecks.run(library: library)
        // M34-00a: Stops down's one rescan note on All sources leaves room for the list.
        await RescanNoteFitChecks.run(library: library)
    }
}

/// M17-04, carried over from 1.0.0: the lens picker, dropping a folder on the
/// window, and a custom accent (its relaunch half is `-checkAccentKept`).
@MainActor
enum CarriedOverChecks {
    typealias C = InteractionCheck
    /// The custom accent the check sets, and finds again after a relaunch.
    static let accent = RGB(hex: 0xD4572A)
    static let lens = "XF18-55mmF2.8-4 R LM OIS"

    /// Pick a lens on Focal lengths: the axis and the counts change; All lenses brings them back.
    static func lensPicker() async {
        guard let sample = C.element("tile.sample") else { return C.check(false, "a sample tile for the lens picker") }
        await C.click(sample, x: 0.96, y: 0.68)
        guard await C.wait({ C.exists("back") }) else { return C.check(false, "the sample's statistics open") }
        await C.settle(400)
        await C.show("focalLengths")
        let allLenses = C.containsText("One bar per 35mm-equivalent length")
        let total = C.element("statistics.total").flatMap { $0.axLabel ?? $0.axValue } ?? ""
        C.check(allLenses, "Focal lengths with all lenses: a 35mm-equivalent axis")
        await C.press("lensPicker")
        guard await C.wait(timeout: 3, { C.descendants(ofWindowsNamed: "Popover").contains { $0.axRole == "AXButton" && ($0.axLabel ?? "").contains(lens) } }),
              let option = C.descendants(ofWindowsNamed: "Popover").first(where: { $0.axRole == "AXButton" && ($0.axLabel ?? "").contains(lens) }) else {
            return C.check(false, "the lens list offers \(lens)")
        }
        await C.click(option)
        C.check(await C.wait { C.containsText("One bar per focal length as shot") }, "picking a lens: the axis is as shot")
        C.check(await C.wait { C.containsText("Photos with this lens") }, "picking a lens: the total is the lens's")
        let lensTotal = C.element("statistics.total").flatMap { $0.axLabel ?? $0.axValue } ?? ""
        C.check(lensTotal != total && !lensTotal.isEmpty, "picking a lens: the count changes (\(total) → \(lensTotal))")
        C.check(C.element("lensPicker").map { ($0.axLabel ?? "").contains(lens) } ?? false, "the picker names the lens")
        C.check(await C.wait { C.descendants(ofWindowsNamed: "Popover").isEmpty }, "picking a lens closes the list")
        await C.settle(300)
        await C.press("lensPicker")
        guard await C.wait(timeout: 3, { C.descendants(ofWindowsNamed: "Popover").contains { $0.axLabel == "All lenses" } }),
              let all = C.descendants(ofWindowsNamed: "Popover").first(where: { $0.axLabel == "All lenses" }) else {
            return C.check(false, "the lens list offers All lenses")
        }
        await C.click(all)
        C.check(await C.wait { C.containsText("One bar per 35mm-equivalent length") }, "All lenses: the 35mm-equivalent axis is back")
        C.check(await C.wait { (C.element("statistics.total").flatMap { $0.axLabel ?? $0.axValue } ?? "") == total },
                "All lenses: the count is back")
        await C.key(.escape)
        _ = await C.wait { !C.exists("back") }
    }

    /// A folder dragged onto the window and dropped is added and scanned. A real
    /// AppKit drag: started in the app's own window, moved and released by posted mouse events.
    /// M19-01: with a scanned Lightroom tile (the core's synthetic fixture), no drop changes
    /// that tile: not a folder, not an alias of a folder (which is a folder once resolved),
    /// and not a file that is neither, whose message is a notice above the grid instead.
    static func dropFolder(library: Library) async {
        let base = FileManager.default.temporaryDirectory.appending(path: "dropped-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Dropped trips", directoryHint: .isDirectory)
        guard (try? InventedPhotos.write(into: folder)) != nil else { return C.check(false, "a folder to drop") }
        library.addFixtureLightroom()
        await library.waitForScans()
        // Its first scan may open its statistics by itself (M11-01); back to the grid.
        if await C.wait(timeout: 2, { C.exists("back") }) { await C.press("back") }
        _ = await C.wait { !C.exists("back") }
        let lightroom = library.lightroom
        C.check(lightroom.record != nil && lightroom.photoCount > 0 && lightroom.phase == .idle,
                "the Lightroom tile is scanned (\(lightroom.photoCount) photos)")
        // M19-01: the Lightroom tile's Rescan, on the fixture (no UI test rescans a real library).
        let generation = library.scanGeneration
        let completedBefore = library.completedTileRescan?.serial ?? 0
        if let tile = C.element("tile.lightroom"), let rescan = C.button("Rescan", in: tile) {
            await C.click(rescan)
            C.check(await C.wait { library.scanGeneration != generation || library.lightroom.isScanning }, "Rescan on the Lightroom tile rescans it")
            await library.waitForScans()
            C.check(library.lightroom.phase == .idle && library.lightroom.photoCount == lightroom.photoCount,
                    "and ends with the same \(lightroom.photoCount) photos")
            // M23-02: the rescan, once completed, opens the tile's statistics, and only that opens them.
            C.check(await C.wait { C.exists("back") } && library.completedTileRescan?.id == library.lightroom.id
                    && (library.completedTileRescan?.serial ?? 0) > completedBefore,
                    "the completed rescan opens the Lightroom statistics")
            await C.press("back")
            _ = await C.wait { !C.exists("back") }
        } else {
            C.check(false, "the Lightroom tile has a Rescan button")
        }
        let rescanned = library.lightroom

        let before = library.folders.count
        await drag(folder)
        C.check(await C.wait { library.folders.count == before + 1 }, "a folder dropped on the window is added")
        C.check(library.folders.last?.url?.standardizedFileURL == folder.standardizedFileURL, "it is the folder dropped")
        await library.waitForScans()
        C.check(library.folders.last?.record != nil && library.folders.last?.photoCount == 12, "and scanned: 12 photos")
        // M11-01: its first scan opens its statistics by itself; back to the grid.
        if await C.wait(timeout: 2, { C.exists("back") }) { await C.press("back") }
        _ = await C.wait { !C.exists("back") }
        C.check(library.lightroom == rescanned, "dropping a folder leaves the Lightroom tile as it was (\(library.lightroom.phase))")
        if let id = library.folders.last?.id { library.removeFolder(id) }
        await library.waitForScans()

        // A Finder alias of a folder: the drop is a folder once the alias is resolved.
        let alias = base.appending(path: "Alias of trips")
        if let data = try? folder.bookmarkData(options: .suitableForBookmarkFile) { try? URL.writeBookmarkData(data, to: alias) }
        C.check(FileManager.default.fileExists(atPath: alias.path), "an alias of the folder to drop")
        await drag(alias)
        C.check(await C.wait { library.folders.count == before + 1 }, "an alias of a folder dropped on the window adds the folder")
        await library.waitForScans()
        if await C.wait(timeout: 2, { C.exists("back") }) { await C.press("back") }
        _ = await C.wait { !C.exists("back") }
        C.check(library.lightroom == rescanned, "dropping an alias of a folder leaves the Lightroom tile as it was (\(library.lightroom.phase))")
        if library.folders.count == before + 1, let id = library.folders.last?.id { library.removeFolder(id) }
        await library.waitForScans()

        // A file that is neither a library nor a folder: a message, and every tile as it was.
        let file = base.appending(path: "Notes.txt")
        try? Data("Not photos".utf8).write(to: file)
        let notices = library.notices.count
        await drag(file)
        C.check(await C.wait { library.notices.count == notices + 1 }, "dropping a file that is neither shows a message")
        C.check(library.notices.first?.message == "Drop a Lightroom library or a folder of photos.", "the message says what to drop")
        C.check(library.lightroom == rescanned, "dropping a file leaves the Lightroom tile as it was (\(library.lightroom.phase))")
        C.check(library.folders.count == before, "and adds nothing")
        if let notice = library.notices.first { library.dismiss(notice) }
    }

    /// Drags `url` from the empty band right of "Choose a" to the middle of the grid, and drops it.
    private static func drag(_ url: URL) async {
        guard let window = C.window, let content = window.contentView else { return }
        let start = NSPoint(x: window.frame.maxX - 120, y: window.frame.maxY - 140)
        let end = NSPoint(x: window.frame.midX, y: window.frame.midY - 80)
        let source = DragSource()
        var monitor: Any?
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let at = content.convert(event.locationInWindow, from: nil)
            item.setDraggingFrame(NSRect(x: at.x - 16, y: at.y - 16, width: 32, height: 32),
                                  contents: NSImage(systemSymbolName: "folder", accessibilityDescription: nil))
            content.beginDraggingSession(with: [item], event: event, source: source)
            return nil
        }
        await C.drag(from: start, to: end)
        if let monitor { NSEvent.removeMonitor(monitor) }
        await C.settle(300)
    }

    private final class DragSource: NSObject, NSDraggingSource {
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    }

    /// Settings › Custom: a colour from the system colour panel becomes the accent.
    static func setCustomAccent() async {
        await C.press("settings")
        guard await C.wait({ C.exists("accent.Custom") }) else { return C.check(false, "Settings shows the accents") }
        await C.press("accent.Custom")
        guard await C.wait(timeout: 3, { C.descendants(ofWindowsNamed: "Popover").contains { $0.axRole == "AXColorWell" } }),
              let well = C.descendants(ofWindowsNamed: "Popover").first(where: { $0.axRole == "AXColorWell" }) else {
            return C.check(false, "Custom opens a colour well")
        }
        await C.click(well)
        guard await C.wait(timeout: 3, { NSColorPanel.shared.isVisible }) else { return C.check(false, "the colour well opens the colour panel") }
        // As a pick in the panel does: the panel's colour changes and it tells the well.
        NSColorPanel.shared.color = NSColor(srgbRed: accent.red, green: accent.green, blue: accent.blue, alpha: 1)
        C.check(await C.wait { C.isSelected("accent.Custom") }, "the custom colour is the accent")
        let stored = LaunchEnvironment.defaults.string(forKey: Appearance.storageKey) ?? ""
        C.check(AccentChoice(storageValue: stored) == .custom(accent), "it is stored (\(stored))")
        NSColorPanel.shared.close()
        await C.key(.escape)
        await C.press("back")
    }

    /// After a relaunch with `-keepIsolated`: the custom accent is still the one set.
    static func accentKept() async -> [String] {
        let stored = LaunchEnvironment.defaults.string(forKey: Appearance.storageKey) ?? ""
        C.check(AccentChoice(storageValue: stored) == .custom(accent), "after a relaunch the custom accent is kept (\(stored))")
        C.check(Appearance(defaults: LaunchEnvironment.defaults).colors.accent == AccentColors(rgb: accent).accent,
                "and the app draws in it")
        return C.failuresSoFar
    }
}

/// M17-03 on the statistics screen: every shortcut in the table, the View menu,
/// arrows that belong to a focused handle, and Escape one level at a time.
@MainActor
private enum StatisticsChecks {
    typealias C = InteractionCheck

    static func selected() -> String? { C.placeShowing() }

    static func menuItem(_ title: String) -> NSMenuItem? {
        func find(_ menu: NSMenu?) -> NSMenuItem? {
            for item in menu?.items ?? [] {
                if item.title == title { return item }
                if let found = find(item.submenu) { return found }
            }
            return nil
        }
        return find(NSApp.mainMenu)
    }

    /// The View menu brought up to date as opening it would: SwiftUI fills its items in lazily.
    static func refreshViewMenu() {
        guard let menu = NSApp.mainMenu?.items.first(where: { $0.title == "View" })?.submenu else { return }
        menu.delegate?.menuNeedsUpdate?(menu)
        menu.update()
    }

    /// The View menu's items as it shows them when opened: opened on the window,
    /// read once AppKit has filled it in, and closed.
    static func openedViewMenuTitles() -> [String] {
        guard let menu = NSApp.mainMenu?.items.first(where: { $0.title == "View" })?.submenu,
              let content = C.window?.contentView else { return [] }
        final class Reader: NSObject {
            nonisolated(unsafe) let menu: NSMenu
            nonisolated(unsafe) var titles: [String] = []
            init(_ menu: NSMenu) { self.menu = menu }
            @objc func read() {
                titles = menu.items.map(\.title)
                menu.cancelTrackingWithoutAnimation()
            }
        }
        let reader = Reader(menu)
        let timer = Timer(timeInterval: 0.4, target: reader, selector: #selector(Reader.read), userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        menu.popUp(positioning: nil, at: NSPoint(x: 40, y: content.bounds.height - 40), in: content)
        return reader.titles
    }

    static func enabled(_ title: String) -> Bool {
        refreshViewMenu()
        return menuItem(title)?.isEnabled ?? false
    }

    static func openSample() async {
        guard let sample = C.element("tile.sample") else { return C.check(false, "a sample tile") }
        await C.click(sample, x: 0.96, y: 0.68)
        C.check(await C.wait { C.exists("back") }, "the sample's statistics open")
        await C.settle(500)
    }

    /// Chooses a View menu item, as a click in the menu does.
    static func perform(_ title: String) {
        refreshViewMenu()
        guard let item = menuItem(title), let menu = item.menu else { return C.check(false, "a menu item \(title)") }
        menu.performActionForItem(at: menu.index(of: item))
    }

    static func rangeLabel() -> String { C.element("range.label").map { $0.axLabel ?? $0.axValue ?? "" } ?? "" }

    static func run(library: Library) async {
        // The View menu: every item with its shortcut, and no key equivalent used twice in the menu bar.
        let table: [(String, String, NSEvent.ModifierFlags)] = [
            ("Back to Sources", "[", .command),
            ("Previous Statistic", String(UnicodeScalar(NSLeftArrowFunctionKey)!), []),
            ("Next Statistic", String(UnicodeScalar(NSRightArrowFunctionKey)!), []),
            ("Next Chart Kind", "e", .command), ("Reset Date Range", "0", .command), ("Rescan Source", "r", .command),
            ("Copy Share Image", "c", [.command, .shift]), ("Share Image…", "s", [.command, .shift]),
            ("Save View…", "s", .command),
        ] + StripTab.all.map { ($0.title, String($0.number), NSEvent.ModifierFlags.command) }
        // The arrows are the menu's only while they change statistic (on the grid they are the grid's).
        await openSample()
        refreshViewMenu()
        for (title, key, modifiers) in table {
            let item = menuItem(title)
            let mask = item?.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control]) ?? []
            C.check(item?.menu?.title == "View" && item?.keyEquivalent.lowercased() == key && mask == modifiers,
                    "View › \(title) has its shortcut (\(item?.menu?.title ?? "no menu"), \(item?.keyEquivalent ?? "-"))")
        }
        var used: [String: [String]] = [:]
        func collect(_ menu: NSMenu?) {
            for item in menu?.items ?? [] {
                if !item.keyEquivalent.isEmpty, used.values.allSatisfy({ !$0.contains(item.title) }) || item.menu?.title == "View" {
                    let mask = item.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control])
                    let key = "\(mask.rawValue)-\(item.keyEquivalent.lowercased())\(item.keyEquivalent != item.keyEquivalent.lowercased() ? "-shift" : "")"
                    used[key, default: []].append(item.title)
                }
                collect(item.submenu)
            }
        }
        collect(NSApp.mainMenu)
        let clashes = used.values.filter { $0.count > 1 }
        C.check(clashes.isEmpty, "no shortcut is used twice in the menu bar \(clashes)")
        // M19-01: one window and no tabs, so no tab items. AppKit adds the View menu's
        // ones as the menu opens, so the menu is opened, read and closed.
        let tabTitles = ["Show Tab Bar", "Hide Tab Bar", "Show All Tabs", "Show Previous Tab", "Show Next Tab",
                         "Move Tab to New Window", "Merge All Windows"]
        let shown = openedViewMenuTitles() + (NSApp.windowsMenu?.items ?? []).map(\.title)
        C.check(!shown.contains("Previous Statistic") ? false : shown.filter(tabTitles.contains).isEmpty,
                "the View and Window menus have no tab items \(shown.filter(tabTitles.contains))")
        await C.key(.character("["), .command)
        _ = await C.wait(timeout: 2) { !C.exists("back") }
        C.check(!enabled("Next Statistic") && !enabled("Back to Sources"), "on the grid the statistics items are disabled")
        C.check(menuItem("Next Statistic")?.keyEquivalent.isEmpty == true, "on the grid the arrows are not the menu's")
        await openSample()

        // Command-1 to 8, Left and Right stopping at the ends.
        await C.key(.character("1"), .command)
        C.check(await C.wait(timeout: 2) { selected() == "brands" }, "Command-1 shows Brands")
        await C.key(.left)
        C.check(selected() == "brands", "Left at the first statistic stays")
        await C.key(.right)
        C.check(await C.wait(timeout: 2) { selected() == "cameras" }, "Right shows the next statistic")
        await C.key(.left)
        C.check(await C.wait(timeout: 2) { selected() == "brands" }, "Left shows the previous statistic")
        // M32-02: Command-1 to Command-7 open the seven places; 04 Lenses on the view used last.
        for tab in StripTab.all {
            await C.key(.character(String(tab.number)), .command)
            let expected = tab.places[0].id
            C.check(await C.wait(timeout: 2) { tab.hasViews ? tab.places.contains { $0.id == selected() } : selected() == expected },
                    "Command-\(tab.number) shows \(tab.title) (\(selected() ?? "-"))")
        }
        await C.key(.character("6"), .command)
        _ = await C.wait(timeout: 2) { selected() == "countries" }
        for key in ["8", "9"] {
            await C.key(.character(key), .command)
            await C.settle(300)
            C.check(selected() == "countries", "Command-\(key) does nothing (\(selected() ?? "-"))")
        }
        // M28-04: My gear is the last place: Right from Countries goes there and stops there.
        await C.key(.right)
        C.check(await C.wait(timeout: 2) { selected() == "gear" }, "Right from Countries shows My gear")
        await C.key(.right)
        C.check(selected() == "gear", "Right at My gear, the last place, stays")
        await C.key(.character("7"), .command)
        C.check(selected() == "gear", "Command-7 shows My gear")
        await C.key(.left)
        C.check(await C.wait(timeout: 2) { selected() == "countries" }, "Left from My gear shows Countries")

        // Command-E (M24-02): the next of the kinds the statistic has, round again; nothing on Years.
        await C.key(.character("1"), .command)
        _ = await C.wait(timeout: 2) { selected() == "brands" }
        let kinds = ["chart.pie", "chart.bar", "chart.overTime"]
        let first = kinds.firstIndex { C.isSelected($0) } ?? 0
        for step in 1...3 {
            let expected = kinds[(first + step) % kinds.count]
            await C.key(.character("e"), .command)
            C.check(await C.wait(timeout: 2) { C.isSelected(expected) }, "Command-E steps to \(expected) (step \(step))")
        }
        await C.key(.character("5"), .command)
        _ = await C.wait(timeout: 2) { selected() == "years" }
        C.check(!enabled("Next Chart Kind"), "Command-E is disabled on Years (bars only)")
        C.check(!enabled("Rescan Source"), "Command-R is disabled for the sample")
        C.check(!enabled("Reset Date Range"), "Command-0 is disabled with no range")

        // A range handle takes the arrows; Escape gives them back; the next Escape goes back.
        await C.key(.character("2"), .command)
        _ = await C.wait(timeout: 2) { selected() == "cameras" }
        let allTime = rangeLabel()
        // The handle's element spans the handle, which sits half outside the track at its
        // right end: a press on its outer half takes it too.
        let upperFrame = C.element("range.upper")?.axFrame
        if let handle = upperFrame { await C.click(NSPoint(x: handle.midX + 4, y: handle.midY)) }
        C.check(await C.wait(timeout: 2) { !enabled("Next Statistic") }, "with a handle focused, the menu's arrows are disabled")
        await C.key(.left)
        await C.key(.left)
        await C.key(.left, .shift)
        C.check(await C.wait(timeout: 3) { rangeLabel() != allTime }, "Left moves the focused handle (\(rangeLabel()))")
        C.check(selected() == "cameras", "Left with a handle focused does not change statistic")
        C.check(await C.wait(timeout: 2) { enabled("Reset Date Range") }, "with a range, Command-0 is enabled")
        await C.key(.escape)
        C.check(C.exists("back"), "the first Escape from a focused handle stays on the screen")
        C.check(await C.wait(timeout: 2) { enabled("Next Statistic") }, "after Escape the arrows change statistic again")
        await C.key(.right)
        C.check(await C.wait(timeout: 2) { selected() == "phoneCameras" }, "Right changes statistic once the handle lets go")
        await C.key(.character("0"), .command)
        C.check(await C.wait(timeout: 3) { rangeLabel().hasPrefix("ALL TIME") || rangeLabel().hasPrefix("All time") },
                "Command-0 resets the range (\(rangeLabel()))")

        // The lens list holds Escape and the arrows while it is open.
        await C.show("focalLengths")
        await C.press("lensPicker")
        C.check(await C.wait(timeout: 2) { NSApp.windows.contains { $0.isVisible && $0.className.contains("Popover") } },
                "the lens list opens")
        C.check(!enabled("Next Statistic"), "with the lens list open, the menu's arrows are disabled")
        await C.key(.escape)
        C.check(await C.wait(timeout: 2) { !NSApp.windows.contains { $0.isVisible && $0.className.contains("Popover") } },
                "Escape closes the lens list")
        C.check(C.exists("back") && selected() == "focalLengths", "and stays on Focal lengths")

        // Shift-Command-C copies the share image; the clipboard is put back afterwards.
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.pasteboardItems?.map { item in item.types.compactMap { type in item.data(forType: type).map { (type, $0) } } } ?? []
        pasteboard.clearContents()
        // On this Mac another app (Raycast, it seems) takes Shift-Command-C and Shift-Command-S
        // system-wide, so they are not typed here: the View menu's items are used, whose
        // shortcuts the table above checked.
        perform("Copy Share Image")
        let copied = await C.wait(timeout: 5) { pasteboard.data(forType: .png) != nil }
        let size = pasteboard.data(forType: .png).flatMap(NSBitmapImageRep.init(data:)).map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) }
        C.check(copied && size == CGSize(width: 2400, height: 1800), "Shift-Command-C's item copies a 2400 × 1800 PNG")
        pasteboard.clearContents()
        pasteboard.writeObjects(saved.map { pairs in
            let item = NSPasteboardItem()
            for (type, data) in pairs { item.setData(data, forType: type) }
            return item
        })

        // Shift-Command-S opens the sheet; Escape closes the sheet first, and nothing else.
        perform("Share Image…")
        C.check(await C.wait(timeout: 5) { C.window?.attachedSheet != nil }, "Shift-Command-S's item opens the Share image sheet")
        C.check(!enabled("Back to Sources"), "with the sheet up, the statistics items are disabled")
        await C.key(.escape)
        C.check(await C.wait(timeout: 3) { C.window?.attachedSheet == nil }, "Escape closes the sheet")
        await C.settle(300)
        C.check(C.exists("back"), "and the screen stays")

        // M25-03: Command-S opens the Save view sheet, its field filled in and holding the keys;
        // Escape cancels it, saves nothing, and the screen stays.
        let views = SavedViewList.shared(for: LaunchEnvironment.defaults)
        let before = views.views.views.count
        C.check(enabled("Save View…"), "Save View… is enabled on a statistic with something to draw")
        await C.key(.character("s"), .command)
        C.check(await C.wait(timeout: 5) { C.window?.attachedSheet != nil }, "Command-S opens the Save view sheet")
        await C.settle(400)
        let field = C.window?.attachedSheet?.firstResponder
        C.check(field is NSTextView, "the name field has the keyboard (\(field.map { String(describing: type(of: $0)) } ?? "none"))")
        if let editor = field as? NSTextView {
            C.check(!editor.string.isEmpty && editor.selectedRange().length == (editor.string as NSString).length,
                    "the field holds the suggested name, selected (\(editor.string))")
        }
        C.check(!enabled("Save View…") && !enabled("Back to Sources"), "with the sheet up, the statistics items are disabled")
        await C.key(.escape)
        C.check(await C.wait(timeout: 3) { C.window?.attachedSheet == nil }, "Escape closes the Save view sheet")
        await C.settle(300)
        C.check(views.views.views.count == before, "and saves nothing (\(before) → \(views.views.views.count))")
        C.check(C.exists("back"), "and the screen stays")
        // Typing replaces the selected suggestion; Return saves; the screen stays.
        await C.key(.character("s"), .command)
        _ = await C.wait(timeout: 5) { C.window?.attachedSheet != nil }
        await C.settle(400)
        for character in "zx" { await C.key(.character(String(character))) }
        await C.key(.return)
        C.check(await C.wait(timeout: 3) { C.window?.attachedSheet == nil }, "Return saves and closes the sheet")
        await C.settle(300)
        // Two keys typed: two letters, whichever the keyboard layout makes of them.
        C.check(views.views.views.count == 1 && views.views.views.first?.name.count == 2,
                "typing replaced the suggestion (\(views.views.views.map(\.name)))")
        C.check(C.exists("back"), "and the screen stays")
        for view in views.views.views { views.remove(named: view.name) }

        // Escape goes back; so does Command-[.
        await C.key(.escape)
        C.check(await C.wait(timeout: 2) { !C.exists("back") && C.exists("tile.sample") }, "Escape goes back to the grid")
        if let folder = C.element("tile.folder.1") {
            await C.click(folder, x: 0.96, y: 0.68)
            _ = await C.wait { C.exists("back") }
            await C.settle(400)
            // Command-R rescans the open source.
            let generation = library.scanGeneration
            C.check(enabled("Rescan Source"), "Command-R is enabled for a folder")
            await C.key(.character("r"), .command)
            C.check(await C.wait { library.scanGeneration != generation || library.isScanning }, "Command-R rescans the folder")
            await library.waitForScans()
            await C.key(.character("["), .command)
            C.check(await C.wait(timeout: 2) { !C.exists("back") }, "Command-[ goes back to the grid")
        }
    }
}

/// M17-02 on the sources grid: a click on a tile's body opens it, a click on
/// its own button does only that, and the arrow keys and Return.
@MainActor
private enum SourcesChecks {
    typealias C = InteractionCheck

    static func run(library: Library) async {
        // M19-01: the photo stack is decoration, hidden from accessibility; the tile is the one thing to press.
        let stacked = await C.wait(timeout: 20) { library.tilePhotos.stack(for: library.folders.first?.record?.id) != nil }
        C.check(stacked, "the folder tile has a photo stack")
        await C.settle(400)
        let stackNodes = C.element("tile.folder.1").map { C.descendants($0) }?.filter {
            $0.axIdentifier == "tilePhotos" || ($0.axLabel ?? "").range(of: #"^\d+ photos?$"#, options: .regularExpression) != nil
        } ?? []
        C.check(stackNodes.isEmpty, "the photo stack is hidden from accessibility \(stackNodes.map { "\($0.axRole ?? "-") \($0.axLabel ?? "")" })")
        // A click on the folder tile's body, away from its buttons, opens its statistics.
        let folder = C.element("tile.folder.1")
        // VoiceOver reads the tile's texts as text and its buttons by their names.
        let roles = folder.map { C.descendants($0).map { "\($0.axRole ?? "-") \($0.axLabel ?? "")" } } ?? []
        C.check(roles.contains { $0.caseInsensitiveCompare("AXButton Rescan") == .orderedSame } && roles.contains("AXButton Open") && !roles.contains { $0.hasPrefix("AXButton") && $0.localizedCaseInsensitiveContains("invented trips") },
                "the folder tile's texts are text, its buttons Rescan and Open \(roles)")
        await C.click(folder, x: 0.96, y: 0.68)
        C.check(await C.wait { C.exists("back") }, "a click on a scanned tile's body opens its statistics")
        C.check(C.containsText("Invented trips"), "the statistics are the folder's")
        await C.press("back")
        C.check(await C.wait { C.exists("tile.folder.1") && !C.exists("back") }, "back on the grid")
        await C.click(C.element("tile.folder.1"), x: 0.5, y: 0.55)
        C.check(await C.wait { C.exists("back") }, "a click on a scanned tile's name opens its statistics")
        await C.press("back")
        _ = await C.wait { !C.exists("back") }

        // A click on the tile's own Rescan button rescans. M23-02: once the rescan completes, its
        // statistics open by themselves, through the completed rescan; back to the grid.
        let generation = library.scanGeneration
        let completedBefore = library.completedTileRescan?.serial ?? 0
        if let folder = C.element("tile.folder.1"), let rescan = C.button("Rescan", in: folder) {
            await C.click(rescan)
            C.check(await C.wait { library.scanGeneration != generation || library.isScanning }, "Rescan rescans the folder")
            await library.waitForScans()
            C.check(await C.wait { C.exists("back") } && library.completedTileRescan?.id == library.folders.first?.id
                    && (library.completedTileRescan?.serial ?? 0) > completedBefore,
                    "the completed rescan opens the folder's statistics")
            await C.press("back")
            _ = await C.wait { !C.exists("back") }
        } else {
            C.check(false, "the folder tile has a Rescan button")
        }
        await library.waitForScans()

        // The sample's Open button opens its statistics once.
        if let sample = C.element("tile.sample"), let open = C.button("Open", in: sample) {
            await C.click(open)
            C.check(await C.wait { C.exists("back") }, "the sample's Open button opens its statistics")
            await C.press("back")
            _ = await C.wait { !C.exists("back") }
        }

        // Arrows: the first selects the first tile, Right moves on, Return opens.
        await C.settle(300)
        await C.key(.right)
        C.check(await C.wait(timeout: 2) { C.isSelected("tile.lightroom") }, "the first arrow selects the first tile")
        await C.key(.right)
        await C.key(.right)
        C.check(await C.wait(timeout: 2) { C.isSelected("tile.folder.1") && !C.isSelected("tile.lightroom") },
                "Right moves the selection to the folder")
        await C.key(.return)
        C.check(await C.wait { C.exists("back") }, "Return opens the selected tile's statistics")
        await C.press("back")
        _ = await C.wait { !C.exists("back") }
        await C.settle(300)
        C.check(C.isSelected("tile.folder.1"), "coming back, the folder is still selected")
        await C.key(.left)
        C.check(await C.wait(timeout: 2) { C.isSelected("tile.applePhotos") }, "Left moves back a tile")
        await C.key(.down)
        C.check(C.isSelected("tile.applePhotos"), "Down with no row below stays")
        await C.key(.right)
        await C.key(.right)
        await C.key(.right)
        await C.key(.right)
        C.check(await C.wait(timeout: 2) { C.isSelected("tile.addFolder") }, "Right stops at the last tile")
    }

    /// M16-01's Apple Photos tile without access: its body opens the statistics; Allow
    /// access stays its own button. Last: it adds an All sources tile, which moves the others.
    static func photosWithoutAccess(library: Library) async {
        library.simulate("photos-no-access")
        await C.settle(500)
        if let photos = C.element("tile.applePhotos") {
            C.check(C.button("Allow access", in: photos) != nil, "Apple Photos without access offers Allow access")
            await C.click(photos, x: 0.5, y: 0.5)
            C.check(await C.wait { C.exists("back") }, "a click on Apple Photos without access opens its statistics")
            await C.press("back")
            _ = await C.wait { !C.exists("back") }
        }
    }
}
/// M29-00c: the accessibility press, the one VoiceOver sends on VO-Space, performed on the
/// element as an assistive app does: on "Smaller items" it opens the row, and a second closes
/// it; on a gear row it ticks it; on the gear switch's choice it shows that view; on Another it
/// steps on. Ticks go to this isolated run's own settings only, and are taken off again.
@MainActor
enum PressChecks {
    typealias C = InteractionCheck

    /// Sends the accessibility press to `node`; whether the element has the press at all. (What
    /// it returns is a BOOL, not an object, so it is not read.)
    @discardableResult
    static func press(_ node: AXNode?) -> Bool {
        if let element = node as? NSAccessibilityProtocol { return element.accessibilityPerformPress() }
        guard let node, node.responds(to: NSSelectorFromString("accessibilityPerformPress")) else { return false }
        _ = node.perform(NSSelectorFromString("accessibilityPerformPress"))
        return true
    }

    static func run(library: Library) async {
        // From the grid: the large invented library, which folds a list on every statistic.
        while C.exists("back") {
            await C.key(.escape)
            await C.settle(300)
        }
        let before = Set(C.elements().compactMap(\.axIdentifier).filter { $0.hasPrefix("tile.folder.") })
        library.addLargeInventedFolder()
        guard await C.wait(timeout: 60, {
            library.folders.last.map { $0.record != nil && $0.url?.lastPathComponent == "Invented large" } ?? false
        }) else { return C.check(false, "the large invented folder is read") }
        guard await C.wait(timeout: 10, { Set(C.elements().compactMap(\.axIdentifier).filter { $0.hasPrefix("tile.folder.") }).count > before.count }),
              let id = Set(C.elements().compactMap(\.axIdentifier).filter { $0.hasPrefix("tile.folder.") }).subtracting(before).first,
              C.element(id) != nil else { return C.check(false, "the large invented folder's tile") }
        // The new tile is below the window's edge at its size: the window is made taller to
        // click it, and put back once the statistics are open.
        guard let window = C.window else { return }
        let frame = window.frame
        let screen = window.screen?.visibleFrame ?? frame
        FileHandle.standardError.write(Data("  press checks: the window at \(frame) on \(screen), made taller for the tile, then put back\n".utf8))
        window.setFrame(NSRect(x: frame.minX, y: screen.minY, width: frame.width, height: screen.height), display: true)
        await C.settle(600)
        if let tile = C.element(id) { await C.click(tile, x: 0.96, y: 0.68) }
        defer { window.setFrame(frame, display: true) }
        guard await C.wait(timeout: 10, { C.exists("back") }) else { return C.check(false, "the large invented folder's statistics open") }
        await C.key(.character("2"), .command)
        _ = await C.wait(timeout: 3) { C.isSelected("statistic.cameras") }
        guard await C.wait(timeout: 10, { C.exists("statistics.smallerItems") }) else {
            return C.check(false, "Cameras has a Smaller items row on the large invented library")
        }
        func state() -> String? { C.element("statistics.smallerItems")?.axValue }
        if state() == "Open" { press(C.element("statistics.smallerItems")) }
        _ = await C.wait(timeout: 3) { state() == "Closed" }
        let took = press(C.element("statistics.smallerItems"))
        C.check(await C.wait(timeout: 3) { state() == "Open" }, "an accessibility press opens Smaller items (took it: \(took), now \(state() ?? "-"))")
        await C.settle(400)
        press(C.element("statistics.smallerItems"))
        C.check(await C.wait(timeout: 3) { state() == "Closed" }, "a second accessibility press closes it (now \(state() ?? "-"))")

        // My gear: a row, the switch and Another, which worked already in M28.
        await C.key(.character("7"), .command)
        guard await C.wait(timeout: 10, { C.exists("gear.row") }) else { return C.check(false, "My gear lists rows") }
        press(C.element("gear.view.cameras"))
        C.check(await C.wait(timeout: 3) { C.isSelected("gear.view.cameras") }, "an accessibility press on Cameras shows Cameras")
        // Rows by place: the tick is part of what a row reads, so its label changes.
        func row(_ index: Int) -> AXNode? { C.elements().filter { $0.axIdentifier == "gear.row" }.dropFirst(index).first }
        func ticked(_ index: Int) -> Bool { row(index)?.axValue.map { $0.contains("ticked") && !$0.contains("not") } ?? false }
        press(row(0))
        C.check(await C.wait(timeout: 3) { ticked(0) }, "an accessibility press on a gear row ticks it (\(row(0)?.axValue ?? "-"))")
        // Six cameras ticked, for a pick with more than one candidate.
        for index in 1..<6 {
            press(row(index))
            _ = await C.wait(timeout: 3) { ticked(index) }
        }
        press(C.element("gear.view.mine"))
        C.check(await C.wait(timeout: 3) { C.isSelected("gear.view.mine") }, "an accessibility press on Mine shows Mine")
        // M29-04: Another says where it is, "Another, 2 of 6".
        func position() -> String? { C.element("gear.another").flatMap(\.axLabel).flatMap { $0.lowercased().contains(" of ") ? $0 : nil } }
        if await C.wait(timeout: 3, { position() != nil }) {
            let before = position()
            press(C.element("gear.another"))
            C.check(await C.wait(timeout: 3) { position() != before }, "an accessibility press on Another steps on (\(before ?? "-") → \(position() ?? "-"))")
        } else {
            C.check(false, "six ticked cameras give a pick with Another and a count")
        }
        // M29-04: what VoiceOver reads, and what Full Keyboard Access can reach: every row, each
        // choice of the switch and Another are buttons; the panel is one element.
        let buttons = C.elements().filter { node in
            node.axIdentifier.map { $0 == "gear.row" || $0.hasPrefix("gear.view.") || $0 == "gear.another" } ?? false
        }
        C.check(buttons.count >= 5 && buttons.allSatisfy { $0.axRole == NSAccessibility.Role.button.rawValue },
                "My gear's rows, switch and Another are buttons (\(buttons.map { "\($0.axIdentifier ?? "-") \($0.axRole ?? "-")" }))")
        let first = row(0)
        C.check(first.map { ($0.axLabel ?? "").contains(", camera, ") && ($0.axLabel ?? "").contains(" photo") && ($0.axLabel ?? "").contains("last used") } ?? false,
                "a gear row reads its name, kind, photos and last use (\(first?.axLabel ?? "-"), \(first?.axValue ?? "-"))")
        // (Drawn in capitals, and so read: VoiceOver reads "CHOSEN" as the word.)
        C.check(C.element("gear.view.mine")?.axValue?.lowercased() == "chosen" && C.element("gear.view.cameras")?.axValue?.lowercased() == "not chosen",
                "the switch says which is chosen (\(C.element("gear.view.mine")?.axValue ?? "-"))")
        C.check(C.element("gear.another")?.axLabel?.lowercased().hasPrefix("another, ") == true, "Another says where it is (\(C.element("gear.another")?.axLabel ?? "-"))")
        let pick = C.element("gear.pick")
        C.check(pick?.axLabel?.hasPrefix("Take out today: ") == true && C.elements().filter { $0.axIdentifier == "gear.facts" || $0.axIdentifier == "gear.years" }.isEmpty,
                "the panel is one element (\(pick?.axLabel ?? "-"))")
        C.check(C.elements().contains { $0.axIdentifier == "gear.row" && ($0.axLabel ?? "").hasSuffix("today's pick") },
                "the pick's row says it is today's pick")
        // Untick them again, through the rows.
        press(C.element("gear.view.cameras"))
        _ = await C.wait(timeout: 3) { C.isSelected("gear.view.cameras") }
        for index in 0..<6 {
            press(row(index))
            _ = await C.wait(timeout: 3) { !ticked(index) }
        }
        C.check(OwnedGearMemory(defaults: LaunchEnvironment.defaults).load().marks.isEmpty, "and a second press unticks them")
        await C.key(.character("2"), .command)
        // Back to the grid as the checks after this one expect it: the invented folder taken
        // away again (from the isolated store; nothing on disk changes).
        while C.exists("back") {
            await C.key(.escape)
            await C.settle(300)
        }
        if let invented = library.folders.last(where: { $0.url?.lastPathComponent == "Invented large" }) {
            library.removeFolder(invented.id)
        }
        _ = await C.wait(timeout: 10) { C.element(id) == nil }
        await C.settle(400)
    }
}
#endif
