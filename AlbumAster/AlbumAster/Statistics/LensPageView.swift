import AsterCore
import SwiftUI

/// M36-04: the Lenses list and chart, and over them the page of the lens opened from a row. The
/// list stays where it is under the page, hidden and out of reach, so Back shows it exactly as it
/// was left: chart kind, split, scroll position, opened Smaller items.
///
/// The page is read here and not in the screen's body: opening one makes the page, and does not
/// make the list and its chart again.
struct ListOrLensPage<List: View>: View {
    let model: StatisticsModel
    /// A page opened (`nil`), or the page of this lens closed: the keyboard goes to the screen, for
    /// Escape, or back to the lens's row.
    let takeKeys: (_ closed: String?) -> Void
    /// Opens the Share image sheet.
    let share: () -> Void
    @ViewBuilder let list: List

    var body: some View {
        let page = model.lensPage
        ZStack(alignment: .topLeading) {
            list
                .opacity(page == nil ? 1 : 0)
                .allowsHitTesting(page == nil)
                .disabled(page != nil)
                .accessibilityHidden(page != nil)
            if let page {
                LensPageView(page: page, close: { model.closeLensPage() }, share: page.item.photos > 0 ? share : nil,
                             resetRange: model.dateRange == nil ? nil : { model.resetRange() })
            }
        }
        .onChange(of: page?.lens) { closed, open in if (closed == nil) != (open == nil) { takeKeys(closed) } }
    }
}

/// The page of one lens: who it is on the left, its kind's small charts on the paper panel (M37:
/// four for a zoom, three for a prime, two for a phone's lens). Nothing on it scrolls.
struct LensPageView: View {
    let page: LensPage
    let close: () -> Void
    /// `nil` with no photo in the range.
    let share: (() -> Void)?
    /// While a range is set.
    var resetRange: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            column.frame(width: LensPageFacts.width).frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            LensPagePanel(page: page, resetRange: resetRange)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lensPage")
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(action: close) {
                    HStack(spacing: 8) {
                        Text("←").accessibilityHidden(true)
                        Text("All lenses")
                    }
                    .labelText(13, tracking: 0.1)
                    .frame(minHeight: Theme.minHitTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("lensPage.back")
                .lensPageFrame("back")
                Spacer()
                ShareImageButton(action: share, ink: Theme.ink, off: Theme.rule).fixedSize()
                    .lensPageFrame("share")
            }
            LensPageFacts(page: page)
        }
        .lensPageFrame("column")
    }
}

/// The lens's name and what is known of it. The name's type steps down until the name is on at
/// most two lines and everything fits, by the rule of My gear's pick; nothing else changes size.
struct LensPageFacts: View {
    let page: LensPage
    @Environment(\.accentColors) private var accent
    private var item: ItemPage { page.item }

    /// "Lens" and the name, largest first; the last cuts the name in the middle of its second line.
    struct Step: Hashable {
        let serif: CGFloat, name: CGFloat
        /// Less air between the parts; the type stays.
        var tight = false
        var cuts = false
        var spacing: CGFloat { tight ? 8 : 14 }
        var padding: CGFloat { tight ? 6 : 9 }
    }
    static let steps = [Step(serif: 28, name: 76), Step(serif: 28, name: 64), Step(serif: 26, name: 56), Step(serif: 24, name: 48),
                                Step(serif: 22, name: 40), Step(serif: 22, name: 32), Step(serif: 22, name: 32, tight: true),
                                Step(serif: 22, name: 32, tight: true, cuts: true)]

    /// The column's width.
    static let width: CGFloat = 430

    var body: some View {
        GeometryReader { space in
            let step = Self.step(for: page, height: space.size.height)
            // The last step is there should the arithmetic ever be wrong by a point.
            ViewThatFits(in: .vertical) {
                layout(Self.steps[step])
                layout(Self.steps[Self.steps.count - 1])
            }
        }
    }

    /// The first step at which the name takes two lines at most, no word of it is broken and the
    /// column is no taller than `height`; else the last. Worked out from the type's own measures:
    /// building every step to measure it took as long as all the rest of the page.
    static func step(for page: LensPage, height: CGFloat) -> Int {
        steps.dropLast().firstIndex { step in
            let font = Self.font(step.name)
            let lines = lines(of: page, font: font)
            return lines.count <= 2 && lines.allSatisfy { textWidth($0, font) <= width }
                && columnHeight(page, step: step, nameHeight: lineHeight(font) * CGFloat(lines.count)) <= height
        } ?? steps.count - 1
    }

    static func font(_ size: CGFloat) -> NSFont { NSFont(name: Typography.displayFontName, size: size) ?? .systemFont(ofSize: size) }

    /// The name's lines in `font`, whole words on each; a word wider than the column has a line to
    /// itself. A phone lens's name is on one line, or breaks at its dot, which then goes (M37-00a).
    static func lines(of page: LensPage, font: NSFont) -> [String] {
        let whole = lines(of: page.item.label, font: font)
        return whole.count > 1 ? page.nameParts.flatMap { lines(of: $0, font: font) } : whole
    }

    /// The type of a phone lens's name whose phone alone is wider than the column at the last step
    /// ("iPad Pro (12.9-inch) (4th generation)"): smaller, to 24 points, before the name is cut.
    static func partSize(_ page: LensPage, step: Step) -> CGFloat {
        stride(from: step.name, to: 24, by: -1).first { size in
            page.nameParts.allSatisfy { textWidth($0.uppercased(), font(size)) <= width }
        } ?? 24
    }

    private static func lines(of text: String, font: NSFont) -> [String] {
        text.uppercased().split(separator: " ").reduce(into: []) { lines, word in
            if let line = lines.last, textWidth(line + " " + word, font) <= width { lines[lines.count - 1] = line + " " + word } else { lines.append(String(word)) }
        }
    }

    private static func textWidth(_ text: String, _ font: NSFont) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }

    /// The name with its words held together: text also breaks after a slash or a hyphen, which
    /// left "F/" at the end of one line and "2.8L" on the next.
    private static func unbroken(_ label: String) -> String {
        label.replacingOccurrences(of: "/", with: "/\u{2060}").replacingOccurrences(of: "-", with: "-\u{2060}")
    }

    #if DEBUG
    /// For the check: the same choice, made by laying out every step.
    @MainActor static func measuredStep(for page: LensPage, height: CGFloat) -> Int {
        let facts = LensPageFacts(page: page)
        return steps.dropLast().indices.first { index in
            let host = NSHostingController(rootView: facts.layout(steps[index]).frame(width: width))
            @MainActor func measured(_ text: String) -> CGFloat {
                NSHostingController(rootView: Text(text.uppercased()).displayText(steps[index].name).fixedSize()).sizeThatFits(in: CGSize(width: 9_999, height: 999)).width
            }
            // What must stay on one line: each word; or, of a name broken at its dot, each half.
            let whole = page.nameParts.count == 2 && measured(page.item.label) > width ? page.nameParts : page.item.label.split(separator: " ").map(String.init)
            return whole.allSatisfy { measured($0) <= width } && host.sizeThatFits(in: CGSize(width: width, height: 2_000_000)).height <= height
        } ?? steps.count - 1
    }
    #endif

    private static func lineHeight(_ font: NSFont) -> CGFloat { ceil(font.ascender - font.descender + font.leading) }

    private static func columnHeight(_ page: LensPage, step: Step, nameHeight: CGFloat) -> CGFloat {
        let label = NSFont.systemFont(ofSize: 12), number = NSFont(name: Typography.displayFontName, size: 40) ?? label
        let serif = NSFont(name: Typography.serifFontName, size: step.serif) ?? label
        let factsHeight = page.lines.reduce(CGFloat(0)) { total, line in
            let box = (line.text.uppercased() as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                                                   options: .usesLineFragmentOrigin, attributes: [.font: label, .kern: 1.2])
            return total + ceil(box.height) + 2 * step.padding
        }
        // "PHOTOS" stands on the number's baseline, the share under it.
        let below = max(-number.descender, page.item.photos > 0 ? -label.descender + 2 + lineHeight(label) : 0)
        return lineHeight(serif) + nameHeight + ceil(number.ascender + below) + factsHeight + 2 * step.spacing
    }

    private func layout(_ step: Step) -> some View {
        VStack(alignment: .leading, spacing: step.spacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Lens").font(Typography.serif(step.serif))
                name(step)
                    .foregroundStyle(accent.accent)
                    .lensPageFrame("name")
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(item.photos.formatted()).font(Typography.display(40)).monospacedDigit().fixedSize()
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.photosNoun).labelText(12, tracking: 0.12)
                    if item.photos > 0 {
                        Text(item.shareLine).labelText(12, weight: .regular, tracking: 0.08).foregroundStyle(Theme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("lensPage.photos")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(page.lines) { line in
                    Text(line.text).labelText(12, weight: .regular, tracking: 0.1)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, step.padding)
                        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
                        .accessibilityIdentifier("lensPage.\(line.id)")
                }
            }
            .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lensPageFrame("facts")
    }

    @ViewBuilder private func name(_ step: Step) -> some View {
        if page.nameParts.count == 2, Self.lines(of: page, font: Self.font(step.name)).count > 1 {
            // Broken at its dot: a line for the phone, a line for its camera.
            VStack(alignment: .leading, spacing: 0) {
                ForEach(page.nameParts, id: \.self) { part in
                    if step.cuts {
                        Text(part).displayText(Self.partSize(page, step: step)).lineLimit(1).truncationMode(.middle)
                    } else {
                        PickName(text: part, size: step.name, cut: false)
                    }
                }
            }
            .accessibilityElement()
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel(item.label)
            .accessibilityIdentifier("lensPage.name")
        } else {
            PickName(text: step.cuts ? item.label : Self.unbroken(item.label), size: step.name, cut: step.cuts)
                .accessibilityLabel(item.label)
                .accessibilityIdentifier("lensPage.name")
        }
    }
}

/// The small charts of a page in its kind's arrangement: on the page's panel, and on the lens
/// card's at the card's size.
struct LensPageCharts: View {
    let page: LensPage
    var metrics = PageChartMetrics.screen

    var body: some View {
        VStack(spacing: 18) {
            ForEach(page.charts, id: \.self) { row in
                HStack(spacing: 36) {
                    ForEach(row, id: \.self) { chart in
                        PageChartView(chart: chart, item: page.item, metrics: metrics).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
    }
}

/// The paper panel: the charts, or the line for a range with no photo.
private struct LensPagePanel: View {
    let page: LensPage
    let resetRange: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if page.item.photos == 0 {
                NothingToDraw(text: page.range == nil ? "No photos with this lens." : "No photos with this lens in this range.", resetRange: resetRange)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LensPageCharts(page: page)
            }
            Text("04").font(Typography.display(44)).accessibilityHidden(true)
        }
        .foregroundStyle(Theme.panelInk)
        .padding(24)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .background(Theme.panel)
        .lensPageFrame("panel")
    }
}
