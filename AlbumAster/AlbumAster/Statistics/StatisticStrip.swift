import AsterCore
import SwiftUI

/// The numbered strip of statistics across the top, and at its right end what the screen
/// puts there (M25-03: the Saved list).
///
/// M30-00c: the strip chooses its step by arithmetic, not by a `ViewThatFits` that measured
/// six steps of nine names on every layout of the screen. The nine names and SAVED's place are
/// constants: each name is measured once (`StripMetrics`), and the first step whose total
/// width fits what the strip has beside SAVED is the only one drawn. The strip's own width and
/// SAVED's are read as they change; a range tick changes neither.
struct StatisticStrip<Trailing: View>: View {
    /// M32-02: the place showing; its tab is the one lit.
    let place: StripPlace
    /// A tab pressed: 04 Lenses opens on the view used last.
    var select: (StripTab) -> Void
    @ViewBuilder var trailing: Trailing
    @Environment(\.accentColors) private var accent
    /// The strip's width and SAVED's, as laid out; `nil` until first laid out.
    @State private var stripWidth: CGFloat?
    @State private var trailingWidth: CGFloat?

    /// What the names have: the strip less the spacer's 14 points and SAVED, as the `HStack`
    /// gives its first, higher-priority child.
    private var available: CGFloat? {
        guard let stripWidth, let trailingWidth else { return nil }
        return stripWidth - StripMetrics.spacerMinimum - trailingWidth
    }

    var body: some View {
        let step = StripMetrics.step(fitting: available)
        #if DEBUG
        let _ = StripFit.drawnStep = step
        #endif
        HStack(spacing: 0) {
            names(StripPlace.steps[step])
                .layoutPriority(1)
            Spacer(minLength: StripMetrics.spacerMinimum)
            trailing.fixedSize()
                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { trailingWidth = $0 }
        }
        // The width the strip is offered, whatever the names drawn take: with both a minimum and
        // a maximum, the frame always takes the width proposed to it, so a step drawn too wide
        // (before the first measure, or as the window narrows) cannot make itself look as if it fits.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { stripWidth = $0 }
        #if DEBUG
        // `-onlyStripSteps`: the `ViewThatFits` this replaces, drawn unseen over the strip with
        // the same proposal, so the check can compare the steps the two choose.
        .overlay { if StripFit.comparing { reference } }
        #endif
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(Theme.ink).frame(height: Theme.ruleWidth) }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.ink).frame(height: Theme.ruleWidth) }
    }

    private func names(_ step: (spacing: CGFloat, short: Bool)) -> some View {
        #if DEBUG
        let _ = TickProbe.count("strip step built")
        #endif
        return HStack(spacing: step.spacing) {
            ForEach(StripTab.all) { item in
                let on = item.contains(place)
                Button { select(item) } label: {
                    StripLabel(number: item.number, title: step.short ? item.shortTitle : item.title)
                        .foregroundStyle(on ? accent.accent : Theme.ink)
                        .frame(minHeight: Theme.minHitTarget)
                        .overlay(alignment: .bottom) { if on { Rectangle().fill(accent.accent).frame(height: 3) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("statistic.\(item.id)")
            }
        }
        .fixedSize()
    }

    #if DEBUG
    /// The strip as M28 and M29 drew it, for the check only: unseen, untouchable, not read.
    private var reference: some View {
        HStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                ForEach(Array(StripPlace.steps.enumerated()), id: \.offset) { index, step in
                    names(step)
                        .onAppear { StripFit.referenceStep = index }
                }
            }
            .layoutPriority(1)
            Spacer(minLength: StripMetrics.spacerMinimum)
            trailing.fixedSize()
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    #endif
}

/// One name on the strip: its number and its title, at their own width.
struct StripLabel: View {
    let number: Int
    let title: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(String(format: "%02d", number)).font(Typography.body(11, weight: .semibold))
            Text(title).displayText(19).tracking(0.57)
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// M33-03: on Stops down, a source last scanned before 1.5.0: its photos' maximum apertures are
/// not read yet; the name and widest-shot rules still answer meanwhile. The Rescan button is the
/// source's own (nothing rescans without it); greyed while it cannot (another scan running).
struct RescanNote: View {
    /// The sources' names on All sources; `nil` on a source's own screen.
    let name: String?
    let rescan: (() -> Void)?

    /// M34-00a: "Lightroom", "Lightroom and Apple Photos", "Lightroom, Apple Photos and Trips".
    static func names(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        return names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " and " + last
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Text([name, "Rescan to read each lens's maximum aperture"].compactMap { $0 }.joined(separator: " · "))
                .font(Typography.body(12)).foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { rescan?() } label: {
                Text("Rescan").labelText(12, tracking: 0.1)
                    .foregroundStyle(rescan == nil ? Theme.switchInactive : Theme.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 30)
                    .overlay(Rectangle().stroke(rescan == nil ? Theme.switchInactive : Theme.ink, lineWidth: Theme.ruleWidth))
                    .frame(minHeight: Theme.minHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(rescan == nil)
            .fixedSize()
            .accessibilityIdentifier("statistics.rescanForMaximums")
        }
        .accessibilityElement(children: .contain)
    }
}

/// M32-02: the views of 04 Lenses, a second row under the strip, in the strip's style and a
/// smaller size: Lenses · Focal ranges · Focal lengths · Apertures (Stops down joins in M33).
/// Each name on one line at its own width, the one showing in the accent and underlined. Built
/// for five names; the width checks measure it with all five at the minimum window.
struct LensViewsRow: View {
    let place: StripPlace
    var select: (StripPlace) -> Void
    @Environment(\.accentColors) private var accent

    /// The row's height: what the chart gives up on tab 04.
    static let height: CGFloat = 36
    static let spacing: CGFloat = 22

    var body: some View {
        HStack(spacing: Self.spacing) {
            ForEach(StripTab.lenses.places) { item in
                let on = item == place
                Button { select(item) } label: {
                    LensViewLabel(title: item.title)
                        .foregroundStyle(on ? accent.accent : Theme.ink)
                        .frame(height: Self.height)
                        .overlay(alignment: .bottom) { if on { Rectangle().fill(accent.accent).frame(height: 2) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("lensView.\(item.id)")
            }
        }
        .fixedSize()
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height)
        #if DEBUG
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { ScreenFit.lensViewsRowHeight = $0 }
        #endif
    }

    /// The row's width with `titles` and its spacing, as drawn: for the width checks.
    static func width(_ titles: [String]) -> CGFloat {
        titles.map { StripMetrics.measure(LensViewLabel(title: $0)) }.reduce(0, +) + spacing * CGFloat(max(titles.count - 1, 0))
    }
}

/// One view's name on the row under the strip: the strip's display type, smaller.
struct LensViewLabel: View {
    let title: String

    var body: some View {
        Text(title).displayText(15).tracking(0.45).lineLimit(1).fixedSize()
    }
}

#if DEBUG
/// M32-02: what the width and fit checks read of the screen as it was last laid out.
enum ScreenFit {
    nonisolated(unsafe) static var lensViewsRowHeight: CGFloat = 0
    nonisolated(unsafe) static var chartPanelHeight: CGFloat = 0
}
#endif

/// M30-00c: the widths of the strip's names, measured once, and the step that fits a width.
/// The names and the type are constants, so nothing here is measured again; this is the one
/// cache M30 allows, and the only one.
@MainActor
enum StripMetrics {
    /// The spacer between the names and SAVED never goes below this.
    static let spacerMinimum: CGFloat = 14

    /// Each name's width, full and short, by tab, measured by SwiftUI's own layout once.
    private static let widths: [(full: CGFloat, short: CGFloat)] = StripTab.all.map { tab in
        (measure(StripLabel(number: tab.number, title: tab.title)),
         measure(StripLabel(number: tab.number, title: tab.shortTitle)))
    }

    static func measure(_ label: some View) -> CGFloat {
        NSHostingController(rootView: label)
            .sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)).width
    }

    /// Each step's total width: its names and the spaces between them.
    static let stepWidths: [CGFloat] = StripPlace.steps.map { step in
        widths.map { step.short ? $0.short : $0.full }.reduce(0, +) + step.spacing * CGFloat(widths.count - 1)
    }

    /// The first step whose names fit `available`, else the last, as `ViewThatFits` chose;
    /// the first while the strip has not been laid out yet.
    static func step(fitting available: CGFloat?) -> Int {
        guard let available else { return 0 }
        return stepWidths.firstIndex { $0 <= available } ?? StripPlace.steps.count - 1
    }
}

#if DEBUG
/// The step the strip last drew (M28-04), for the width check and the report; and (M30-00c)
/// the step the old `ViewThatFits` chose, when `-onlyStripSteps` compares them.
enum StripFit {
    nonisolated(unsafe) static var drawnStep = 0
    nonisolated(unsafe) static var referenceStep: Int?
    static let comparing = CommandLine.arguments.contains("-onlyStripSteps")
}
#endif
