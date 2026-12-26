import AsterCore
import SwiftUI

/// The legend of a split chart (M19-04): the split's name, then a swatch and a name
/// for each segment kind in stack order, on at most two lines. Names are shortened
/// with the rule bar labels use, more if two lines need it. A named series with no
/// photos in the current range is dimmed. Drawn from the split summary alone, so the
/// share card can draw it too.
struct SplitLegend: View {
    let split: SplitSummary
    let colors: [String: Color]
    /// M20-02: hovering an item lights its series (or its rank) in every bar.
    var hovered: Binding<HoveredSegment?> = .constant(nil)
    var fontSize: CGFloat = 11
    /// M26-00c: the share card's legend of a split with a unit may take a third line, so
    /// that no name is cut there.
    var onCard = false

    /// The height of `lines` lines of items.
    private func height(_ lines: Int) -> CGFloat { (fontSize + 5) * CGFloat(lines) + 6 * CGFloat(lines - 1) }

    private var variants: [Variant] { Self.variants(split.split, onCard: onCard) }
    private var mostLines: Int { variants.map(\.lines).max() ?? 2 }

    private func title(_ variant: Variant) -> String {
        variant.compact ? split.split.compactName ?? split.split.name : split.split.name
    }

    private func name(_ series: SplitSummary.Series, _ variant: Variant) -> String {
        SplitLegend.short(variant.compact && series.kind != .unknown ? split.split.compactLabel(for: series.id) : series.label,
                          limit: variant.limit)
    }

    /// Between two items, and between two lines.
    private static let spacing: CGFloat = 14, lineSpacing: CGFloat = 6

    var body: some View {
        // M37-07: the form is chosen by arithmetic, and it alone is built.
        GeometryReader { space in
            items(form(in: space.size))
        }
        .frame(maxWidth: .infinity, maxHeight: height(mostLines), alignment: .topLeading)
        .foregroundStyle(Theme.panelInk)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("statistics.legend")
    }

    private func items(_ variant: Variant) -> some View {
        FlowLayout(spacing: Self.spacing, lineSpacing: Self.lineSpacing) {
            Text(title(variant)).labelText(fontSize, tracking: 0.14)
            ForEach(split.series) { series in
                HStack(spacing: 6) {
                    Rectangle().fill(colors[series.id] ?? Theme.panelInk).frame(width: 10, height: 10)
                    Text(name(series, variant)).labelText(fontSize, weight: .regular, tracking: 0.08)
                        .lineLimit(1).fixedSize()
                }
                .opacity(series.total == 0 ? 0.4 : 1)
                .contentShape(Rectangle())
                .onHover { inside in
                    if inside { hovered.wrappedValue = HoveredSegment(series: series.id, row: nil) }
                    else if hovered.wrappedValue?.series == series.id { hovered.wrappedValue = nil }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    #if DEBUG
    /// For the check: the form a `ViewThatFits` of them all took until M37-07, by laying each out.
    func measuredForm(in space: CGSize) -> Variant {
        variants.first { variant in
            let tall = NSHostingController(rootView: items(variant)).sizeThatFits(in: CGSize(width: space.width, height: 9_999)).height
            return tall <= space.height && (variant.lines == mostLines || tall <= height(variant.lines) + 0.5)
        } ?? variants[variants.count - 1]
    }
    var mostHeight: CGFloat { height(mostLines) }
    #endif

    /// The first form that fits `space` on the lines it may take, else the last. Each name is
    /// measured once, however many forms write it alike.
    func form(in space: CGSize) -> Variant {
        let heading = LabelMeasure(size: fontSize, weight: .semibold, tracking: 0.14), label = LabelMeasure(size: fontSize)
        var known: [String: CGFloat] = [:]
        func item(_ name: String) -> CGFloat {
            if let width = known[name] { return width }
            let width = 10 + 6 + label.width(name)
            known[name] = width
            return width
        }
        let line = max(heading.height, label.height, 10)
        return variants.first { variant in
            var lines = 1, x = heading.width(title(variant))
            for series in split.series {
                let width = item(name(series, variant))
                if x + Self.spacing + width > space.width { lines += 1; x = width } else { x += Self.spacing + width }
            }
            let tall = line * CGFloat(lines) + Self.lineSpacing * CGFloat(lines - 1)
            return tall <= space.height && (variant.lines == mostLines || tall <= height(variant.lines) + 0.5)
        } ?? variants[variants.count - 1]
    }

    /// The legend's forms, tried in turn until one fits on two lines: the names cut ever
    /// shorter. M25-04: a split with a unit (Focal range) first moves the unit into its name
    /// ("FOCAL RANGE, MM", "UNDER 18", "18–23") before any name is cut.
    /// M26-00c: on the share card, a split with a unit tries its short names on three lines,
    /// uncut, before any name is cut on two.
    struct Variant: Hashable {
        let compact: Bool
        let limit: Int
        var lines = 2
    }

    static func variants(_ split: Split, onCard: Bool = false) -> [Variant] {
        let limits = [22, 16, 12, 8]
        guard split.compactName != nil else { return limits.map { Variant(compact: false, limit: $0) } }
        let uncut = Int.max
        if onCard {
            return [Variant(compact: false, limit: uncut), Variant(compact: true, limit: uncut), Variant(compact: true, limit: uncut, lines: 3)]
                + limits.map { Variant(compact: true, limit: $0, lines: 3) }
        }
        return [Variant(compact: false, limit: limits[0])] + limits.map { Variant(compact: true, limit: $0) }
    }

    /// The bar labels' rule: a long name cut with an ellipsis.
    static func short(_ name: String, limit: Int) -> String {
        name.count <= limit ? name : String(name.prefix(limit - 1)) + "…"
    }
}

/// One line that takes the width of the widest of its forms that fits the width offered, else all
/// of that: what a `ViewThatFits` of the forms would take, without making them (M37-07).
struct OneLineForm: Layout {
    let widths: [CGFloat]
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let offered = proposal.width ?? .infinity
        return CGSize(width: widths.first { $0 <= offered } ?? offered, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Items left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 6

    private func lines(width: CGFloat, subviews: Subviews) -> [[(index: Int, size: CGSize)]] {
        var lines: [[(index: Int, size: CGSize)]] = [[]]
        var x: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + spacing + size.width > width {
                lines.append([])
                x = 0
            }
            x += (x > 0 ? spacing : 0) + size.width
            lines[lines.count - 1].append((index, size))
        }
        return lines
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let lines = lines(width: width, subviews: subviews)
        let height = lines.map { $0.map(\.size.height).max() ?? 0 }.reduce(0, +) + lineSpacing * CGFloat(max(lines.count - 1, 0))
        let widest = lines.map { $0.map(\.size.width).reduce(0, +) + spacing * CGFloat(max($0.count - 1, 0)) }.max() ?? 0
        return CGSize(width: proposal.width ?? widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(width: bounds.width, subviews: subviews) {
            let height = line.map(\.size.height).max() ?? 0
            var x = bounds.minX
            for item in line {
                subviews[item.index].place(at: CGPoint(x: x, y: y + (height - item.size.height) / 2), proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += height + lineSpacing
        }
    }
}
