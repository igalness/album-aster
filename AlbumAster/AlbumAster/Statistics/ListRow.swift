import AsterCore
import SwiftUI

/// One row of the list; the share card draws the same rows (M16-02).
struct ListRow: View {
    let statistic: Statistic
    let row: SummaryRow
    let color: Color
    let lensBrand: String?
    let hovered: Bool
    /// M20-01: with a split on, the row's strip and its second line.
    var split: SplitLine?
    /// M24-01: with Over time drawn, the row's strip of cells and its span line.
    var overTime: OverTimeLine?
    /// M28-02: on "Smaller items", how many items it holds and what a click does.
    var smaller: SmallerLine?
    /// M36-00, M37-07: a hidden copy that only gives the layout the row's height: its name and
    /// numbers, which decide where the name breaks, and room for the chip, the icon and the
    /// "mostly" line, whose sizes are known.
    var measuring = false

    @Environment(\.accentColors) private var accent

    /// "31 other cameras" and "Show all" (or "Show fewer"), drawn in capitals on one line under
    /// the name; "31 others" when the whole line does not fit. Never a broken word.
    struct SmallerLine {
        let items: String
        let action: String
        /// "31 others": the count alone with "others", for a narrow row.
        var short: String { "\(items.prefix { $0 != " " }) others" }
    }

    /// A row over time: its cells in the grid's fills and order (`nil` for an empty cell), and
    /// its second line, widest first ("2019 – 2025 · most in 2022", then shorter, the span
    /// last and never cut); none for a row with no dated photo, which keeps its Bars line.
    struct OverTimeLine {
        let cells: [Color?]
        let forms: [String]
    }

    /// A row's split: its segments' colours in stack order, and its second line, the
    /// "mostly" line or, while one of its bar's segments is hovered, that segment's numbers.
    struct SplitLine {
        let strip: [(color: Color, value: Int)]
        /// The value's name ("XF 23mm F2") after "Mostly" (`lead`, the "mostly" line only), and
        /// its numbers ("· 61%"). When the line does not fit, "Mostly" goes first, then the
        /// name is cut in the middle; the numbers are never cut (M21-00a).
        let text: (lead: String?, name: String, numbers: String)?

        /// - Parameters:
        ///   - hovered: the segment of this row's bar under the pointer, if any.
        init(row: SummaryRow, split: SplitSummary, colors: [String: Color], hovered: SplitSummary.Segment? = nil,
             segments: [SplitSummary.Segment]? = nil, mostly: SplitSummary.Mostly? = nil) {
            // M28-01: a row the chart folds, listed or opened, has its own strip and line.
            strip = (segments ?? split.strip(for: row)).filter { $0.value > 0 }.map { (colors[$0.series] ?? Theme.ink, $0.value) }
            if let hovered {
                text = (nil, hovered.label, "· \(hovered.value.formatted()) · \(Self.percent(hovered.value, of: row.value))")
            } else if let mostly = mostly ?? split.mostlyLine(for: row) {
                // M34-00d: a row that is all phone (Split by Stops down) reads "Phone" alone.
                if mostly.key == ApertureScale.phoneKey, mostly.value == row.value {
                    text = (nil, mostly.label, "")
                } else {
                    text = mostly.key == nil ? (nil, mostly.label, "· 100%")
                        : ("Mostly", mostly.label, "· \(Self.percent(mostly.value, of: row.value))")
                }
            } else {
                text = nil
            }
        }

        /// A whole-number share: "61%".
        static func percent(_ value: Int, of total: Int) -> String {
            (total > 0 ? Double(value) / Double(total) : 0).formatted(.percent.precision(.fractionLength(0)))
        }
    }

    var body: some View {
        #if DEBUG
        let _ = TickProbe.count("list row body")
        #endif
        HStack(spacing: 12) {
            if measuring { Color.clear.frame(width: 20, height: 20) }
            else if let split { SplitStrip(strip: split.strip) }
            else if let overTime { OverTimeStrip(cells: overTime.cells) }
            else { SwatchChip(color: color) }
            icon
            VStack(alignment: .leading, spacing: 1) {
                // Long names wrap to a second line instead of losing their middle.
                Text(row.label).displayText(20).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let split {
                    // M20-01: the "mostly" line takes the place of the brand and device class.
                    if let text = split.text {
                        // M21-00a: the value is what must stay readable. The whole line if it
                        // fits; else without "Mostly"; else the name cut in the middle, so its
                        // start and its end show. Its numbers always show.
                        MostlyLine(text: text, measuring: measuring)
                        .labelText(11, weight: .regular, tracking: 0.08).foregroundStyle(Theme.inkSecondary)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("statistics.mostly")
                    }
                } else if let overTime, !overTime.forms.isEmpty {
                    // M24-01: the span line takes the place of the brand and device class. The
                    // whole line if it fits; else without "most in"; else the span alone.
                    ViewThatFits(in: .horizontal) {
                        ForEach(overTime.forms, id: \.self) { form in
                            Text(form).lineLimit(1).fixedSize()
                        }
                    }
                    .labelText(11, weight: .regular, tracking: 0.08).foregroundStyle(Theme.inkSecondary)
                    .accessibilityIdentifier("statistics.span")
                } else if smaller == nil, let subtitle {
                    Text(subtitle).font(Typography.body(12)).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                }
                // M28-02: on "Smaller items", in place of "All other cameras", or under its strip's line.
                if let smaller {
                    ViewThatFits(in: .horizontal) {
                        smallerWords(smaller.items, smaller.action)
                        smallerWords(smaller.short, smaller.action)
                        smallerWords(nil, smaller.action)
                    }
                    .labelText(11, weight: .regular, tracking: 0.08)
                    .accessibilityIdentifier("statistics.smallerLine")
                }
            }
            Spacer(minLength: 8)
            Text(row.value.formatted()).font(Typography.display(22)).monospacedDigit()
            Text(row.share.formatted(.percent.precision(.fractionLength(1))))
                .font(Typography.body(12.5)).monospacedDigit().foregroundStyle(Theme.inkSecondary)
                .frame(width: 52, alignment: .trailing)
        }
        .padding(.vertical, hasSecondLine ? 4 : 8)
        .padding(.horizontal, 6)
        .background(hovered ? Theme.rule : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    /// The line's words, in the first of its forms that fits: whole; without "Mostly"; the name cut
    /// in its middle. M37-07: chosen by arithmetic from the words' widths, each measured once, and
    /// that form alone is built.
    struct MostlyLine: View {
        let text: (lead: String?, name: String, numbers: String)
        /// The hidden row needs the line's height alone.
        var measuring = false

        static let type = LabelMeasure(size: 11), gap: CGFloat = 4

        /// The width of each form that shows all its words, widest first, and of the last at its widest.
        static func widths(_ text: (lead: String?, name: String, numbers: String)) -> [CGFloat] {
            let numbers = text.numbers.isEmpty ? 0 : gap + type.width(text.numbers)
            return (text.lead.map { [type.width("\($0) \(text.name)") + numbers] } ?? []) + [type.width(text.name) + numbers]
        }

        var body: some View {
            if measuring {
                Color.clear.frame(height: Self.type.height)
            } else {
                let widths = Self.widths(text)
                OneLineForm(widths: widths, height: Self.type.height) {
                    GeometryReader { space in
                        let form = widths.firstIndex { $0 <= space.size.width }
                        HStack(spacing: Self.gap) {
                            if form == 0, let lead = text.lead { Text("\(lead) \(text.name)").lineLimit(1).fixedSize() }
                            else if form != nil { Text(text.name).lineLimit(1).fixedSize() }
                            else { Text(text.name).lineLimit(1).truncationMode(.middle) }
                            if !text.numbers.isEmpty { Text(text.numbers).lineLimit(1).fixedSize() }
                        }
                    }
                }
            }
        }
    }

    private func smallerWords(_ items: String?, _ action: String) -> some View {
        HStack(spacing: 4) {
            if let items {
                Text(items).lineLimit(1).fixedSize().foregroundStyle(Theme.inkSecondary)
                Text("·").fixedSize().foregroundStyle(Theme.inkSecondary)
            }
            Text(action).lineLimit(1).fixedSize().foregroundStyle(accent.accent)
        }
    }

    private var hasSecondLine: Bool {
        if smaller != nil { return true }
        if let split { return split.text != nil }
        if let overTime, !overTime.forms.isEmpty { return true }
        return subtitle != nil
    }

    private var hasIcons: Bool { ["cameras", "lenses", "phoneCameras"].contains(statistic.id) }

    @ViewBuilder private var icon: some View {
        if hasIcons {
            if measuring {
                Color.clear.frame(width: 28, height: 28)
            } else if row.isOther {
                GlyphView(glyph: .more, size: 28, lineWidth: 2)
            } else if statistic.id == "cameras" {
                let brand = CleanUp.splitCameraKey(row.key).brand
                DeviceIcon(deviceClass: CleanUp.deviceClass(cameraKey: row.key), brand: brand, size: 28)
            } else if statistic.id == "phoneCameras" {
                GlyphView(glyph: .phoneLens, size: 28, lineWidth: 1.4)
            } else {
                let isPhone = CleanUp.isDeviceLens(row.key)
                GlyphView(glyph: Glyph.forLens(row.key, isPhone: isPhone) ?? .prime, size: 28, lineWidth: 1.4)
            }
        }
    }

    private var subtitle: String? {
        if row.isOther { return hasIcons ? "All other \(statistic.itemNoun)" : nil }
        switch statistic.id {
        case "cameras":
            let deviceClass = CleanUp.deviceClass(cameraKey: row.key)
            return [CleanUp.splitCameraKey(row.key).brand, deviceClass == .unknown ? nil : deviceClass.displayName]
                .compactMap { $0 }.joined(separator: " · ")
        case "lenses":
            return lensBrand.map { "On \($0) cameras" }
        default:
            return nil
        }
    }
}

/// A series swatch on a small paper chip, so every colour, black included,
/// reads as a colour on the black ground.
struct SwatchChip: View {
    let color: Color

    var body: some View {
        Rectangle().fill(Theme.panel).frame(width: 20, height: 20)
            .overlay(Rectangle().fill(color).frame(width: 12, height: 12))
            .accessibilityHidden(true)
    }
}

/// A list row over time (M24-01): its cells side by side, in the grid's fills and order,
/// empty cells included (left as the paper), at the place and size of the split's strip.
struct OverTimeStrip: View {
    let cells: [Color?]

    var body: some View {
        Rectangle().fill(Theme.panel).frame(width: 20, height: 20)
            .overlay {
                HStack(spacing: 0) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                        Rectangle().fill(cell ?? Theme.panel)
                    }
                }
                .frame(width: 14, height: 12)
            }
            .accessibilityHidden(true)
    }
}

/// A list row's split (M20-01): a small stacked strip of its segments, in the bar's
/// colours and order, on the same paper chip as the swatch it replaces.
struct SplitStrip: View {
    let strip: [(color: Color, value: Int)]

    var body: some View {
        Rectangle().fill(Theme.panel).frame(width: 20, height: 20)
            .overlay {
                GeometryReader { geometry in
                    let total = CGFloat(max(strip.reduce(0) { $0 + $1.value }, 1))
                    HStack(spacing: 0) {
                        ForEach(Array(strip.enumerated()), id: \.offset) { _, piece in
                            Rectangle().fill(piece.color).frame(width: geometry.size.width * CGFloat(piece.value) / total)
                        }
                    }
                }
                .frame(width: 14, height: 12)
            }
            .accessibilityHidden(true)
    }
}
