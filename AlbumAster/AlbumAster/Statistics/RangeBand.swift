import AsterCore
import SwiftUI

/// Where everything sits on the range's track (M14-03): an "Earlier" stub at
/// the far left when Years folds photos into Earlier, then one slot per month
/// from January of the first year on the Years axis to the newest photo's month.
///
/// Handles sit on month boundaries. The lower handle's slot runs from
/// `minLower` (the very start: before the stub, an open start) to the last
/// month; the upper handle's from the first month to the last (an open end).
struct RangeTrack {
    let histogram: MonthHistogram
    let width: CGFloat

    static let stubWidth: CGFloat = 6
    static let stubGap: CGFloat = 6
    /// The narrowest a bar may be before months group into quarters, then years.
    static let minimumBar: CGFloat = 2

    var months: [Month] { histogram.months }
    var count: Int { months.count }
    var hasEarlier: Bool { histogram.earlier > 0 }
    /// Where the first month starts.
    var lead: CGFloat { hasEarlier ? Self.stubWidth + Self.stubGap : 0 }
    var monthWidth: CGFloat { count > 0 ? max(width - lead, 1) / CGFloat(count) : 0 }
    /// The lower handle at the very start: an open start, Earlier included.
    var minLower: Int { hasEarlier ? -1 : 0 }

    /// The handles' slots for a range; `nil` is all time.
    func slots(for range: DateRange?) -> (lower: Int, upper: Int) {
        guard count > 0, let start = histogram.start else { return (0, 0) }
        guard let range else { return (minLower, count - 1) }
        let lower = range.first.map { min(max(start.distance(to: $0), 0), count - 1) } ?? minLower
        let upper = range.last.map { min(max(start.distance(to: $0), max(lower, 0)), count - 1) } ?? count - 1
        return (lower, upper)
    }

    /// The range for two slots: ends at the very start or end are open, and both open is all time.
    func range(lower: Int, upper: Int) -> DateRange? {
        guard let start = histogram.start, count > 0 else { return nil }
        let first = lower <= minLower ? nil : start.advanced(by: lower)
        let last = upper >= count - 1 ? nil : start.advanced(by: upper)
        return first == nil && last == nil ? nil : DateRange(first: first, last: last)
    }

    /// The x of the lower handle at `slot` (the left edge of its month).
    func lowerX(_ slot: Int) -> CGFloat { slot < 0 ? 0 : lead + CGFloat(slot) * monthWidth }
    /// The x of the upper handle at `slot` (the right edge of its month).
    func upperX(_ slot: Int) -> CGFloat { lead + CGFloat(slot + 1) * monthWidth }

    /// The month boundary nearest `x`, from 0 (before the first month) to `count`.
    func boundary(at x: CGFloat) -> Int {
        guard monthWidth > 0 else { return 0 }
        return min(max(Int(((x - lead) / monthWidth).rounded()), 0), count)
    }

    /// The slot under `x`: -1 on the Earlier stub, else a month.
    func slot(at x: CGFloat) -> Int {
        if hasEarlier, x < lead - Self.stubGap / 2 { return -1 }
        guard monthWidth > 0 else { return 0 }
        return min(max(Int(((x - lead) / monthWidth).rounded(.down)), 0), count - 1)
    }

    /// Months per bar: one, three (quarters) or twelve (years), whichever first keeps bars visible.
    var monthsPerBar: Int {
        if monthWidth >= Self.minimumBar { return 1 }
        if monthWidth * 3 >= Self.minimumBar { return 3 }
        return 12
    }

    struct Bar {
        /// Month slots the bar covers.
        let slots: ClosedRange<Int>
        let photos: Int
        let x: CGFloat
        let width: CGFloat
    }

    /// The bars, left to right, the Earlier stub first. Quarters and years
    /// line up with the calendar, since the track starts in January.
    var bars: [Bar] {
        guard count > 0 else { return [] }
        var bars: [Bar] = []
        if hasEarlier { bars.append(Bar(slots: -1 ... -1, photos: histogram.earlier, x: 0, width: Self.stubWidth)) }
        let step = monthsPerBar
        for first in stride(from: 0, to: count, by: step) {
            let last = min(first + step - 1, count - 1)
            let photos = months[first...last].reduce(0) { $0 + histogram.count($1) }
            let x = lead + CGFloat(first) * monthWidth
            let span = CGFloat(last - first + 1) * monthWidth
            // A hairline between neighbours where there is room for one.
            bars.append(Bar(slots: first...last, photos: photos, x: x, width: span >= 3 ? span - 1 : span))
        }
        return bars
    }

    /// Year labels at their Januaries, left to right, never overlapping.
    func yearLabels(spacing: CGFloat = 40) -> [(year: Int, x: CGFloat)] {
        var labels: [(Int, CGFloat)] = []
        var lastX = -CGFloat.infinity
        for (index, month) in months.enumerated() where month.month == 1 {
            let x = lead + CGFloat(index) * monthWidth
            guard x - lastX >= spacing, x + 30 <= width + 2 else { continue }
            labels.append((month.year, x))
            lastX = x
        }
        return labels
    }
}

/// The date range band (M14-03): a label line with the range and its photo
/// count, and a track with the source's photos per month and two handles.
/// Drawn from SwiftUI shapes only, so it renders off screen as on.
struct RangeBand: View {
    let model: StatisticsModel
    /// Gives the keyboard back to the screen (M17-03), so the next Escape goes back.
    var releaseFocus: () -> Void = {}

    @Environment(\.accentColors) private var accent
    @FocusState private var focus: Handle?

    enum Handle: Hashable { case lower, upper }

    static let trackHeight: CGFloat = 40
    static let axisHeight: CGFloat = 14

    var body: some View {
        #if DEBUG
        let _ = TickProbe.count("band body")
        #endif
        VStack(alignment: .leading, spacing: 6) {
            labelLine
            GeometryReader { geometry in
                track(RangeTrack(histogram: model.histogram, width: geometry.size.width))
            }
            .frame(height: Self.trackHeight + 4 + Self.axisHeight)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("range")
        .onChange(of: focus) { _, handle in model.handleFocused = handle != nil }
    }

    // MARK: label line

    private var countText: String {
        let count = model.rangeCount
        let noun = count == 1 ? "photo" : "photos"
        return "\(count.formatted()) \(noun)\(model.isPartial ? " so far" : "")"
    }

    /// "MAR 2019 – AUG 2021": open ends read as the oldest and newest photo's month.
    /// The range the count was made for (M15-00), so the label's range and its
    /// count always change together; the handles follow the pointer at once.
    private var rangeText: String {
        guard let range = model.countedRange, let start = model.histogram.counts.keys.min(), let end = model.histogram.end else {
            return "All time"
        }
        return "\((range.first ?? start).longLabel) – \((range.last ?? end).longLabel)"
    }

    private var labelLine: some View {
        HStack(spacing: 14) {
            Text("\(rangeText) · \(countText)")
                .labelText(12, tracking: 0.12)
                .foregroundStyle(model.countedRange == nil ? Theme.inkSecondary : Theme.ink)
                .contentTransition(.numericText())
                .accessibilityIdentifier("range.label")
            if model.dateRange != nil {
                Button { model.resetRange() } label: {
                    Text("Reset").labelText(11, tracking: 0.1)
                        .padding(.horizontal, 10)
                        .frame(height: 20)
                        .overlay(Rectangle().stroke(Theme.ink, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reset date range")
                .accessibilityIdentifier("range.reset")
            }
            Spacer(minLength: 0)
        }
        .frame(height: 20)
    }

    // MARK: track

    @ViewBuilder private func track(_ track: RangeTrack) -> some View {
        if track.count == 0 {
            Text(model.histogram.undated > 0 ? "No dated photos" : "")
                .font(Typography.body(12)).foregroundStyle(Theme.inkSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let slots = track.slots(for: model.dateRange)
            VStack(alignment: .leading, spacing: 4) {
                ZStack(alignment: .topLeading) {
                    bars(track, slots: slots)
                    handle(.lower, x: track.lowerX(slots.lower), track: track, slots: slots)
                    handle(.upper, x: track.upperX(slots.upper), track: track, slots: slots)
                }
                .frame(height: Self.trackHeight)
                // The end handles sit half outside the track: take presses a grab's width beyond it (M17-03).
                .contentShape(Rectangle().inset(by: -Self.grab))
                .gesture(dragGesture(track))
                .simultaneousGesture(TapGesture(count: 2).onEnded { model.resetRange() })
                axis(track)
            }
        }
    }

    private func bars(_ track: RangeTrack, slots: (lower: Int, upper: Int)) -> some View {
        let peak = max(track.bars.map(\.photos).max() ?? 1, 1)
        let inside = accent.rgb.color
        return Canvas { context, size in
            // The baseline under the bars.
            context.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(Theme.rule))
            for bar in track.bars where bar.photos > 0 {
                let height = max(1, (size.height - 2) * CGFloat(bar.photos) / CGFloat(peak))
                let isInside = bar.slots.upperBound >= slots.lower && bar.slots.lowerBound <= slots.upper
                    && (bar.slots.lowerBound >= 0 || slots.lower < 0)
                let rect = CGRect(x: bar.x, y: size.height - 1 - height, width: max(bar.width, 1), height: height)
                context.fill(Path(rect), with: .color(isInside ? inside : Theme.rule))
            }
        }
        .accessibilityHidden(true)
    }

    private func axis(_ track: RangeTrack) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(track.yearLabels(), id: \.year) { label in
                Text(String(label.year)).font(Typography.body(11)).monospacedDigit()
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize()
                    .offset(x: label.x)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.axisHeight, alignment: .topLeading)
        .clipped()
        .accessibilityHidden(true)
    }

    // MARK: handles

    private func handle(_ which: Handle, x: CGFloat, track: RangeTrack, slots: (lower: Int, upper: Int)) -> some View {
        let focused = focus == which
        let color = focused ? accent.accent : Theme.ink
        return ZStack {
            Rectangle().fill(color).frame(width: 2)
            Rectangle().fill(color).frame(width: 8, height: 18)
                .overlay(Rectangle().fill(Theme.ground).frame(width: 2, height: 8))
        }
        .frame(width: 16, height: Self.trackHeight)
        .contentShape(Rectangle())
        .position(x: x, y: Self.trackHeight / 2)
        // It takes key input (the arrows), so it can hold focus whatever the keyboard navigation setting (M17-03).
        .focusable(interactions: .edit)
        .focused($focus, equals: which)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
            let step = press.modifiers.contains(.shift) ? 12 : 1
            move(which, by: press.key == .leftArrow ? -step : step, track: track)
            return .handled
        }
        .onKeyPress(.escape) {
            // Escape gives the focus back; the next Escape is the screen's (M17-03).
            focus = nil
            releaseFocus()
            return .handled
        }
        .accessibilityElement()
        .accessibilityLabel(which == .lower ? "Start of date range" : "End of date range")
        .accessibilityValue(spoken(which, track: track, slots: slots))
        .accessibilityAdjustableAction { direction in
            move(which, by: direction == .increment ? 1 : -1, track: track)
        }
        .accessibilityIdentifier(which == .lower ? "range.lower" : "range.upper")
    }

    private func spoken(_ which: Handle, track: RangeTrack, slots: (lower: Int, upper: Int)) -> String {
        guard let start = track.histogram.start else { return "" }
        switch which {
        case .lower:
            if slots.lower < 0 { return "Earliest photos" }
            return start.advanced(by: slots.lower).spokenLabel
        case .upper:
            return start.advanced(by: slots.upper).spokenLabel
        }
    }

    /// Keyboard and VoiceOver: one handle by whole months, the count following
    /// at once and everything re-counted a moment after the last step.
    private func move(_ which: Handle, by months: Int, track: RangeTrack) {
        var (lower, upper) = track.slots(for: model.dateRange)
        switch which {
        case .lower: lower = min(max(lower + months, track.minLower), upper)
        case .upper: upper = min(max(upper + months, max(lower, 0)), track.count - 1)
        }
        model.setRange(track.range(lower: lower, upper: upper), final: false)
        settle?.cancel()
        settle = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            model.setRange(model.dateRange, final: true)
        }
    }

    @State private var settle: Task<Void, Never>?

    // MARK: dragging

    private struct Drag {
        enum Target { case lower, upper, span }
        let target: Target
        let lower: Int
        let upper: Int
        /// The press did not start inside the span or on a handle: a click there moves the nearer handle.
        let outside: Bool
    }

    @State private var drag: Drag?

    /// How near a handle a press must be to take it.
    private static let grab: CGFloat = 8

    private func dragGesture(_ track: RangeTrack) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                let current = drag ?? begin(at: value.startLocation.x, track: track)
                drag = current
                let moved = abs(value.translation.width) >= 2
                guard moved || !current.outside else { return }
                model.setRange(slots(for: current, x: value.location.x, translation: value.translation.width, track: track),
                               final: false)
            }
            .onEnded { value in
                guard let current = drag else { return }
                drag = nil
                // A click outside the span moves the nearer handle to the month clicked.
                let click = current.outside && abs(value.translation.width) < 2
                let range = slots(for: current, x: value.location.x, translation: value.translation.width, track: track, click: click)
                model.setRange(range, final: true)
            }
    }

    private func begin(at x: CGFloat, track: RangeTrack) -> Drag {
        let (lower, upper) = track.slots(for: model.dateRange)
        let lowerX = track.lowerX(lower), upperX = track.upperX(upper)
        let dLower = abs(x - lowerX), dUpper = abs(x - upperX)
        let target: Drag.Target
        var outside = false
        if min(dLower, dUpper) <= Self.grab {
            target = dLower < dUpper || (dLower == dUpper && x < (lowerX + upperX) / 2) ? .lower : .upper
        } else if x > lowerX, x < upperX {
            target = .span
        } else {
            target = x <= lowerX ? .lower : .upper
            outside = true
        }
        focus = target == .upper ? .upper : target == .lower ? .lower : focus
        return Drag(target: target, lower: lower, upper: upper, outside: outside)
    }

    /// The range for a drag at `x`, snapped to whole months.
    private func slots(for drag: Drag, x: CGFloat, translation: CGFloat, track: RangeTrack, click: Bool = false) -> DateRange? {
        var lower = drag.lower, upper = drag.upper
        switch drag.target {
        case .lower:
            let slot = click ? track.slot(at: x)
                : track.hasEarlier && x < track.lead - RangeTrack.stubGap / 2 ? -1 : track.boundary(at: x)
            lower = min(max(slot, track.minLower), upper)
        case .upper:
            let slot = click ? track.slot(at: x) : track.boundary(at: x) - 1
            upper = min(max(slot, max(lower, 0)), track.count - 1)
        case .span:
            var shift = track.monthWidth > 0 ? Int((translation / track.monthWidth).rounded()) : 0
            shift = max(shift, track.minLower - drag.lower)
            shift = min(shift, track.count - 1 - drag.upper)
            lower = drag.lower + shift
            upper = drag.upper + shift
            if lower < track.minLower { lower = track.minLower }
        }
        return track.range(lower: lower, upper: upper)
    }
}
