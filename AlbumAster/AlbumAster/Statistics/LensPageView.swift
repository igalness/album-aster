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
    /// The screen takes the keyboard back: Escape is its own.
    let takeKeys: () -> Void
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
                LensPageView(page: page, close: { model.closeLensPage() },
                             resetRange: model.dateRange == nil ? nil : { model.resetRange() })
            }
        }
        .onChange(of: page == nil) { takeKeys() }
    }
}

/// The page of one lens: who it is on the left, four small charts on the paper panel. In M36
/// every lens draws the zoom's arrangement; a prime's and a phone lens's own are M37's. Nothing
/// on it scrolls.
struct LensPageView: View {
    let page: LensPage
    let close: () -> Void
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
            // M37: Share Image takes the right end of this line.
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
            LensPageFacts(item: page.item)
        }
        .lensPageFrame("column")
    }
}

/// The lens's name and what is known of it. The name's type steps down until the name is on at
/// most two lines and everything fits, by the rule of My gear's pick; nothing else changes size.
struct LensPageFacts: View {
    let item: ItemPage
    @Environment(\.accentColors) private var accent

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
            let step = Self.step(for: item, height: space.size.height)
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
    static func step(for item: ItemPage, height: CGFloat) -> Int {
        steps.dropLast().firstIndex { step in
            let font = NSFont(name: Typography.displayFontName, size: step.name) ?? .systemFont(ofSize: step.name)
            let lines = lines(of: item.label, font: font)
            return lines.count <= 2 && lines.allSatisfy { textWidth($0, font) <= width }
                && columnHeight(item, step: step, nameHeight: lineHeight(font) * CGFloat(lines.count)) <= height
        } ?? steps.count - 1
    }

    /// The name's lines in `font`, whole words on each; a word wider than the column has a line to itself.
    static func lines(of label: String, font: NSFont) -> [String] {
        label.uppercased().split(separator: " ").reduce(into: []) { lines, word in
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
    static func measuredStep(for item: ItemPage, height: CGFloat) -> Int {
        let facts = LensPageFacts(item: item)
        return steps.dropLast().indices.first { index in
            let host = NSHostingController(rootView: facts.layout(steps[index]).frame(width: width))
            let word = item.label.uppercased().split(separator: " ").map { word in
                NSHostingController(rootView: Text(String(word)).displayText(steps[index].name).fixedSize()).sizeThatFits(in: CGSize(width: 9_999, height: 999)).width
            }.max() ?? 0
            return word <= width && host.sizeThatFits(in: CGSize(width: width, height: 2_000_000)).height <= height
        } ?? steps.count - 1
    }
    #endif

    private static func lineHeight(_ font: NSFont) -> CGFloat { ceil(font.ascender - font.descender + font.leading) }

    private static func columnHeight(_ item: ItemPage, step: Step, nameHeight: CGFloat) -> CGFloat {
        let label = NSFont.systemFont(ofSize: 12), number = NSFont(name: Typography.displayFontName, size: 40) ?? label
        let serif = NSFont(name: Typography.serifFontName, size: step.serif) ?? label
        let facts = [item.usedLine, item.widestLine, item.mostlyLine, item.stopsLeftLine].compactMap { $0 }
        let factsHeight = facts.reduce(CGFloat(0)) { total, text in
            let box = (text.uppercased() as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                                                   options: .usesLineFragmentOrigin, attributes: [.font: label, .kern: 1.2])
            return total + ceil(box.height) + 2 * step.padding
        }
        // "PHOTOS" stands on the number's baseline, the share under it.
        let below = max(-number.descender, item.photos > 0 ? -label.descender + 2 + lineHeight(label) : 0)
        return lineHeight(serif) + nameHeight + ceil(number.ascender + below) + factsHeight + 2 * step.spacing
    }

    private func layout(_ step: Step) -> some View {
        VStack(alignment: .leading, spacing: step.spacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Lens").font(Typography.serif(step.serif))
                PickName(text: step.cuts ? item.label : Self.unbroken(item.label), size: step.name, cut: step.cuts)
                    .accessibilityLabel(item.label)
                    .foregroundStyle(accent.accent)
                    .accessibilityIdentifier("lensPage.name")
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
                line(item.usedLine, "used", step)
                line(item.widestLine, "widest", step)
                line(item.mostlyLine, "mostly", step)
                line(item.stopsLeftLine, "stopsLeft", step)
            }
            .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lensPageFrame("facts")
    }

    @ViewBuilder private func line(_ text: String?, _ name: String, _ step: Step) -> some View {
        if let text {
            Text(text).labelText(12, weight: .regular, tracking: 0.1)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, step.padding)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
                .accessibilityIdentifier("lensPage.\(name)")
        }
    }
}

/// The paper panel: the four charts in two rows of two, or the line for a range with no photo.
private struct LensPagePanel: View {
    let page: LensPage
    let resetRange: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if page.item.photos == 0 {
                NothingToDraw(text: page.range == nil ? "No photos with this lens." : "No photos with this lens in this range.", resetRange: resetRange)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 18) {
                    HStack(spacing: 36) { chart(.timeline); chart(.companions) }
                    HStack(spacing: 36) { chart(.focalLengths); chart(.apertures) }
                }
            }
            Text("04").font(Typography.display(44)).accessibilityHidden(true)
        }
        .foregroundStyle(Theme.panelInk)
        .padding(24)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .background(Theme.panel)
        .lensPageFrame("panel")
    }

    private func chart(_ chart: PageChart) -> some View {
        PageChartView(chart: chart, item: page.item).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
