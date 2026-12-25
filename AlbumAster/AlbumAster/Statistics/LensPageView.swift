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

/// The lens's name and what is known of it. The name is on one line, in the largest type down to
/// 40 points that holds it; only a longer name takes two, in the largest type that then fits
/// (M38b-00). Nothing else changes size.
/// The name is the headline, so its size is the same for every kind of lens: the size that leaves
/// room for the longest column, a prime's with its lines close together. What then stays free goes
/// between the lines (M38-00a).
struct LensPageFacts: View {
    let page: LensPage
    @Environment(\.accentColors) private var accent
    private var item: ItemPage { page.item }

    /// The type of "Lens" and of the name, and the air between the lines.
    struct Step: Hashable {
        let serif: CGFloat, name: CGFloat
        var air = Air.all[0]
        /// The name is cut in the middle of its second line.
        var cuts = false
    }
    /// The space between the three parts, and above and below each line.
    struct Air: Hashable {
        let spacing: CGFloat, padding: CGFloat
        /// Loosest first.
        static let all = [Air(spacing: 14, padding: 9), Air(spacing: 8, padding: 6), Air(spacing: 6, padding: 4)]
        static let tightest = all[2]
    }
    /// Largest first.
    static let sizes = [Step(serif: 28, name: 76), Step(serif: 28, name: 64), Step(serif: 26, name: 56), Step(serif: 24, name: 48),
                        Step(serif: 22, name: 40), Step(serif: 22, name: 32)]

    /// The smallest type a name takes to stay on one line before it takes two.
    private static let smallestOneLine: CGFloat = 40

    /// The column's width.
    static let width: CGFloat = 430

    var body: some View {
        GeometryReader { space in
            let step = Self.step(for: page, height: space.size.height)
            // The last is there should the arithmetic ever be wrong by a point.
            ViewThatFits(in: .vertical) {
                layout(step, page.lines, share: item.photos > 0)
                layout(Self.last, page.lines, share: item.photos > 0)
            }
        }
    }

    private static let last = Step(serif: 22, name: 32, air: .tightest, cuts: true)

    /// The first size, to `smallestOneLine`, at which the name is on one line and a column with every
    /// line a lens can have is no taller than `height`, the lines close together; else the first at
    /// which it takes two lines at most, no word of it broken, and that column fits;
    /// else the smallest where this page's own lines fit, else that one, cut. Then the most air this
    /// page's own lines leave room for. Worked out from the type's own measures: building every step
    /// to measure it took as long as all the rest of the page.
    static func step(for page: LensPage, height: CGFloat) -> Step {
        let share = page.item.photos > 0
        func holds(_ step: Step, _ column: [LensPage.Line], share: Bool) -> Bool {
            let font = font(step.name), lines = lines(of: page, font: font)
            return lines.count <= 2 && fits(lines, font)
                && columnHeight(column, share: share, step: step, nameLines: lines.count, air: .tightest) <= height
        }
        let every = everyLine(page)
        var step = sizes.first { $0.name >= smallestOneLine && lines(of: page, font: font($0.name)).count == 1 && holds($0, every, share: true) }
            ?? sizes.first { holds($0, every, share: true) } ?? sizes.suffix(1).first { holds($0, page.lines, share: share) } ?? last
        let nameLines = step.cuts ? 2 : lines(of: page, font: font(step.name)).count
        step.air = Air.all.dropFirst(step.cuts ? 1 : 0).first { air in
            columnHeight(page.lines, share: share, step: step, nameLines: nameLines, air: air) <= height
        } ?? .tightest
        return step
    }

    /// The page's lines, and one as tall as it would be for each that a lens can have and this one has not.
    private static func everyLine(_ page: LensPage) -> [LensPage.Line] {
        let ids = Set(page.lines.map(\.id))
        return page.lines + ["used", "focal", "widest", "mostly"].filter { !ids.contains($0) }.map { LensPage.Line(id: $0, text: $0) }
            // The longest is on two lines; a phone's lens has its own in the place of the stops left.
            + (ids.isDisjoint(with: ["stopsLeft", "phone"]) ? [LensPage.Line(id: "stopsLeft", text: "stops\nleft")] : [])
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

    /// Whether every line is inside the column.
    static func fits(_ lines: [String], _ font: NSFont) -> Bool { lines.allSatisfy { textWidth($0, font) <= width } }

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
    /// For the check: the same choice, made by laying out every size.
    @MainActor static func measuredStep(for page: LensPage, height: CGFloat) -> Step {
        let facts = LensPageFacts(page: page)
        @MainActor func fits(_ step: Step, _ lines: [LensPage.Line], share: Bool) -> Bool {
            let host = NSHostingController(rootView: facts.layout(step, lines, share: share).frame(width: width))
            return host.sizeThatFits(in: CGSize(width: width, height: 2_000_000)).height <= height
        }
        let share = page.item.photos > 0
        @MainActor func measured(_ text: String, _ step: Step) -> CGFloat {
            NSHostingController(rootView: Text(text.uppercased()).displayText(step.name).fixedSize()).sizeThatFits(in: CGSize(width: 9_999, height: 999)).width
        }
        @MainActor func holds(_ step: Step, _ lines: [LensPage.Line], share: Bool) -> Bool {
            // What must stay on one line: each word; or, of a name broken at its dot, each half.
            let whole = page.nameParts.count == 2 && measured(page.item.label, step) > width ? page.nameParts : page.item.label.split(separator: " ").map(String.init)
            return whole.allSatisfy { measured($0, step) <= width } && fits(Step(serif: step.serif, name: step.name, air: .tightest), lines, share: share)
        }
        let every = everyLine(page)
        var step = sizes.first { $0.name >= smallestOneLine && measured(page.item.label, $0) <= width && holds($0, every, share: true) }
            ?? sizes.first { holds($0, every, share: true) } ?? sizes.suffix(1).first { holds($0, page.lines, share: share) } ?? last
        step.air = Air.all.dropFirst(step.cuts ? 1 : 0).first { fits(Step(serif: step.serif, name: step.name, air: $0, cuts: step.cuts), page.lines, share: share) } ?? .tightest
        return step
    }
    #endif

    private static func lineHeight(_ font: NSFont) -> CGFloat { ceil(font.ascender - font.descender + font.leading) }

    private static func columnHeight(_ lines: [LensPage.Line], share: Bool, step: Step, nameLines: Int, air: Air) -> CGFloat {
        let label = NSFont.systemFont(ofSize: 12), number = NSFont(name: Typography.displayFontName, size: 40) ?? label
        let serif = NSFont(name: Typography.serifFontName, size: step.serif) ?? label
        let linesHeight = lines.reduce(CGFloat(0)) { total, line in
            let box = (line.text.uppercased() as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                                                   options: .usesLineFragmentOrigin, attributes: [.font: label, .kern: 1.2])
            return total + ceil(box.height) + 2 * air.padding
        }
        // "PHOTOS" stands on the number's baseline, the share under it.
        let below = max(-number.descender, share ? -label.descender + 2 + lineHeight(label) : 0)
        return lineHeight(serif) + lineHeight(font(step.name)) * CGFloat(nameLines) + ceil(number.ascender + below) + linesHeight + 2 * air.spacing
    }

    private func layout(_ step: Step, _ lines: [LensPage.Line], share: Bool) -> some View {
        VStack(alignment: .leading, spacing: step.air.spacing) {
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
                    if share {
                        Text(item.shareLine).labelText(12, weight: .regular, tracking: 0.08).foregroundStyle(Theme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("lensPage.photos")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(lines) { line in
                    Text(line.text).labelText(12, weight: .regular, tracking: 0.1)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, step.air.padding)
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
