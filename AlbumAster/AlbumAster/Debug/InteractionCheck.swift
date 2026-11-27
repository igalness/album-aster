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
        await SourcesChecks.run(library: library)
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
        guard let root = window?.contentView else { return [] }
        var found: [AXNode] = []
        var queue: [AXNode] = [root]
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

    /// Some element's label or value contains `text`.
    static func containsText(_ text: String) -> Bool {
        elements().contains { ($0.axLabel ?? "").localizedCaseInsensitiveContains(text) || ($0.axValue ?? "").localizedCaseInsensitiveContains(text) }
    }

    static func isSelected(_ identifier: String) -> Bool { element(identifier)?.axSelected ?? false }

    // MARK: events

    /// A click at `point` in screen coordinates, as the mouse makes it.
    /// A click at `point` in screen coordinates, made by posting real mouse events
    /// (allowed when the binary is started from a trusted terminal): SwiftUI's
    /// gestures ignore NSEvents made in the app, though its buttons take them.
    static func click(_ point: NSPoint) async {
        guard let screen = NSScreen.screens.first, let window else { return }
        // Only ever a click on this app's own window, in front.
        guard NSApp.isActive, NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == window.windowNumber else {
            return check(false, "the window is in front where the click goes (\(point))")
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

    /// A key press, as the keyboard makes it: down and up, with `modifiers`.
    static func key(_ key: Key, _ modifiers: NSEvent.ModifierFlags = []) async {
        guard let window else { return }
        var flags = modifiers
        if key.isArrow { flags.formUnion([.numericPad, .function]) }
        let ignoring = modifiers.contains(.shift) ? key.characters.lowercased() : key.characters
        let characters = modifiers.contains(.shift) ? key.characters.uppercased() : key.characters
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: characters, charactersIgnoringModifiers: ignoring,
                                            isARepeat: false, keyCode: key.code) {
                NSApp.sendEvent(event)
            }
        }
        await settle(150)
    }
}

/// M17-02 on the sources grid: a click on a tile's body opens it, a click on
/// its own button does only that, and the arrow keys and Return.
@MainActor
private enum SourcesChecks {
    typealias C = InteractionCheck

    static func run(library: Library) async {
        // A click on the folder tile's body, away from its buttons, opens its statistics.
        let folder = C.element("tile.folder.1")
        await C.click(folder, x: 0.96, y: 0.68)
        C.check(await C.wait { C.exists("back") }, "a click on a scanned tile's body opens its statistics")
        C.check(C.containsText("Invented trips"), "the statistics are the folder's")
        await C.press("back")
        C.check(await C.wait { C.exists("tile.folder.1") && !C.exists("back") }, "back on the grid")
        await C.click(C.element("tile.folder.1"), x: 0.5, y: 0.55)
        C.check(await C.wait { C.exists("back") }, "a click on a scanned tile's name opens its statistics")
        await C.press("back")
        _ = await C.wait { !C.exists("back") }

        // A click on the tile's own Rescan button rescans, and does not also open the tile.
        let generation = library.scanGeneration
        if let folder = C.element("tile.folder.1"), let rescan = C.button("Rescan", in: folder) {
            await C.click(rescan)
            C.check(await C.wait { library.scanGeneration != generation || library.isScanning }, "Rescan rescans the folder")
            await C.settle(800)
            C.check(!C.exists("back"), "a click on Rescan does not also open the tile")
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

        // M16-01's Apple Photos tile without access: its body opens the statistics; Allow access stays its own button.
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
#endif
