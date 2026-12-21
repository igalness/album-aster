#if DEBUG
import AppKit
import AsterCore
import SwiftUI

/// M30-00c: the step the strip chooses by arithmetic (`StripMetrics`) against the step the
/// `ViewThatFits` it replaces chooses (drawn unseen over the strip in this mode only), at every
/// window width from the minimum to 2,000 points, with each of the strip's tabs chosen (M32-02:
/// seven), on the sample. Tabs are chosen by accessibility presses; nothing is clicked. At the
/// minimum window the first step already fits, so the same comparison runs again on the strip
/// alone, offscreen, at strip widths that pass every step (M32-02: from the narrowest step less
/// 40 points to the widest plus 40, with SAVED's stand-in and the spacer).
/// Run as `check-clicks-and-keys.sh` runs the app, with `-isolated -checkClicksAndKeys -onlyStripSteps`
/// (add `-narrowStripsOnly` for the offscreen half alone), then open the app to make it active.
@MainActor
enum StripStepCheck {
    typealias C = InteractionCheck

    static func run() async {
        guard let window = C.window, let screen = window.screen?.visibleFrame else { return C.check(false, "a window for the strip steps") }
        guard StripFit.comparing else { return C.check(false, "the strip draws its reference (-onlyStripSteps)") }
        // `-narrowStripsOnly`: the offscreen half alone.
        if CommandLine.arguments.contains("-narrowStripsOnly") { return await narrowStrips() }
        // The sample's statistics, as the other checks open them.
        if !C.exists("back") {
            guard let sample = C.element("tile.sample") else { return C.check(false, "a sample tile") }
            await C.click(sample, x: 0.96, y: 0.68)
            guard await C.wait(timeout: 10, { C.exists("back") }) else { return C.check(false, "the sample's statistics open") }
            await C.settle(500)
        }
        let widths = Array(Int(ContentView.minimumSize.width)...2000)
        var differences: [String] = []
        var unreached: [Int] = []
        var counts: [Int: Int] = [:]
        var compared = 0
        for place in StripTab.all {
            PressChecks.press(C.element("statistic.\(place.id)"))
            guard await C.wait(timeout: 5, { C.isSelected("statistic.\(place.id)") }) else {
                C.check(false, "the strip shows \(place.id)")
                continue
            }
            await C.settle(300)
            for width in widths {
                let height = ContentView.defaultSize.height
                window.setFrame(NSRect(x: screen.minX, y: screen.maxY - height, width: CGFloat(width), height: height), display: true)
                // Two turns of the run loop for the geometry change to come back as state, then as
                // long as half a second for the two to agree: a difference that stays is a difference.
                await C.settle(15)
                let agreed = await C.wait(timeout: 0.5) { StripFit.referenceStep == StripFit.drawnStep }
                let laidOut = Int((window.contentView?.frame.width ?? 0).rounded())
                if laidOut != width { unreached.append(width) }
                compared += 1
                counts[StripFit.drawnStep, default: 0] += 1
                if !agreed {
                    differences.append("\(place.id) at \(width) (laid out \(laidOut)): arithmetic \(StripFit.drawnStep), ViewThatFits \(StripFit.referenceStep.map(String.init) ?? "none")")
                }
            }
        }
        let steps = counts.keys.sorted().map { "step \($0): \(counts[$0]!)" }.joined(separator: ", ")
        FileHandle.standardError.write(Data("stripSteps: step widths \(StripMetrics.stepWidths.map { String(format: "%.2f", $0) })\n".utf8))
        C.check(unreached.isEmpty, "every width from \(widths.first!) to \(widths.last!) was laid out"
                + (unreached.isEmpty ? "" : " (not: \(unreached.count), from \(unreached.first!) to \(unreached.last!))"))
        C.check(differences.isEmpty, "the strip's step by arithmetic equals ViewThatFits's at \(compared) widths and places (\(steps))"
                + (differences.isEmpty ? "" : "; \(differences.count) differ: \(differences.prefix(20))"))
        window.setFrame(NSRect(x: screen.minX, y: screen.maxY - ContentView.defaultSize.height,
                               width: ContentView.defaultSize.width, height: ContentView.defaultSize.height), display: true)
        await narrowStrips()
    }

    /// The strip alone in a borderless window off every screen, at strip widths no window gives,
    /// so that every step is chosen. A stand-in of fixed width takes SAVED's place: both ways of
    /// choosing see the same one.
    private static func narrowStrips() async {
        let beside = 96 + StripMetrics.spacerMinimum
        let widths = Array(Int(StripMetrics.stepWidths.last! + beside - 40)...Int(StripMetrics.stepWidths.first! + beside + 40))
        var differences: [String] = []
        var counts: [Int: Int] = [:]
        var compared = 0
        let offscreen = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: 1250, height: 120), styleMask: [.borderless],
                                 backing: .buffered, defer: false)
        defer { offscreen.orderOut(nil) }
        for place in StripTab.all {
            let host = NSHostingView(rootView: StatisticStrip(place: place.places[0], select: { _ in }) {
                Color.clear.frame(width: 96, height: 20)
            }.environment(\.accentColors, AccentColors(rgb: AccentChoice.default.rgb)))
            offscreen.contentView = host
            offscreen.orderBack(nil)
            offscreen.setFrameOrigin(NSPoint(x: -6000, y: -6000))
            // M32-07: a new host has not measured its width yet and draws the first step until it
            // has: one layout, let settle, before anything is compared. M33-07: one point wider
            // than the first width, so the first width compared is a real change of size; at the
            // same size a first measurement that came late was never taken again.
            offscreen.setContentSize(NSSize(width: CGFloat(widths[0] + 1), height: 120))
            host.layoutSubtreeIfNeeded()
            await C.settle(200)
            for width in widths {
                offscreen.setContentSize(NSSize(width: CGFloat(width), height: 120))
                host.layoutSubtreeIfNeeded()
                await C.settle(15)
                host.layoutSubtreeIfNeeded()
                let agreed = await C.wait(timeout: 0.5) { host.layoutSubtreeIfNeeded(); return StripFit.referenceStep == StripFit.drawnStep }
                compared += 1
                counts[StripFit.drawnStep, default: 0] += 1
                if !agreed {
                    differences.append("\(place.id) at strip width \(width): arithmetic \(StripFit.drawnStep), ViewThatFits \(StripFit.referenceStep.map(String.init) ?? "none")")
                }
            }
        }
        let steps = counts.keys.sorted().map { "step \($0): \(counts[$0]!)" }.joined(separator: ", ")
        C.check(differences.isEmpty && counts.count == StripPlace.steps.count,
                "offscreen, the strip's step by arithmetic equals ViewThatFits's at \(compared) strip widths from \(widths.first!) to \(widths.last!) and places (\(steps))"
                + (differences.isEmpty ? "" : "; \(differences.count) differ: \(differences.prefix(20))"))
    }
}
#endif
