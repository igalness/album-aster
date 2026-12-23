import AsterCore
import SwiftUI

/// My gear (M28-04): the gear list on the left, the only thing that scrolls, and Take out today
/// on the right. No chart switch, Split by, Share image or date band here.
struct GearScreen: View {
    let model: StatisticsModel
    /// Off for rendered screenshots, which cannot scroll and show the rows clipped instead.
    var scrolls = true

    var body: some View {
        let gear = model.gear
        HStack(alignment: .top, spacing: 32) {
            GearListColumn(gear: gear, lensBrands: model.lensBrands, scrolls: scrolls)
                .frame(width: 430)
                .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            TakeOutPanel(gear: gear, lensBrands: model.lensBrands, emptyReason: model.emptyReason(for: Self.cameras))
                .frame(minHeight: 0, maxHeight: .infinity)
        }
        .task {
            // The sources of All sources are known once the screen has loaded.
            await model.loadIfNeeded()
            await gear.open(filters: model.filters)
        }
    }

    static let cameras = Statistic.standard.first { $0.id == "cameras" }!
}

// MARK: the list

private struct GearListColumn: View {
    let gear: GearModel
    let lensBrands: [String: String]
    var scrolls = true

    @Environment(\.accentColors) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // M29-00e: "My GEAR": "My" in the italic that draws the other screens' "Photos by",
            // GEAR in the accent, at the size of their smallest step, on one line.
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("My").font(Typography.serif(22)).fixedSize()
                Text("Gear").headlineText(40).foregroundStyle(accent.accent).lineLimit(1)
                    .accessibilityIdentifier("gear.headline")
            }
            GearSwitch(view: gear.view) { gear.show($0) }
                .fixedSize()
            if gear.list == nil {
                Text("Counting…").labelText().foregroundStyle(Theme.inkSecondary)
            } else if scrolls {
                ScrollView(.vertical) { rows }
                    .scrollIndicators(.automatic)
                    // A new scroll view for each view of the list, at its top.
                    .id(gear.view)
            } else {
                rows.frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
            }
        }
    }

    /// M29-02: the pick showing on the panel; its row's name is in the accent.
    private var pickId: String? { gear.pick?.id }

    private var rows: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(gear.sections) { section in
                if let title = section.title {
                    Text("\(title) · \(section.count.formatted())").labelText(12, tracking: 0.12)
                        .foregroundStyle(Theme.inkSecondary)
                        .padding(.top, section.id == gear.sections.first?.id ? 0 : 18)
                        .padding(.bottom, 6)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("gear.group.\(title.lowercased())")
                }
                ForEach(section.ids, id: \.self) { id in
                    if let row = gear.row(id: id) {
                        GearRow(row: row, lensBrand: lensBrands[row.name], today: gear.today, isPick: row.id == pickId) { gear.toggle(row) }
                    }
                }
                if section.beyond > 0 {
                    Text("And \(section.beyond.formatted()) more").labelText(11, weight: .regular, tracking: 0.08)
                        .foregroundStyle(Theme.inkSecondary).padding(.vertical, 10).padding(.horizontal, 6)
                }
            }
        }
    }
}

/// Mine, Cameras or Lenses (M29-00d), drawn like the chart switch, on the dark ground.
private struct GearSwitch: View {
    let view: GearModel.ListView
    let pick: (GearModel.ListView) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(GearModel.ListView.allCases, id: \.self) { option in
                let on = option == view
                Button { pick(option) } label: {
                    Text(option.title).labelText(12, tracking: 0.1)
                        .foregroundStyle(on ? Theme.panelInk : Theme.ink)
                        .padding(.horizontal, 16)
                        .frame(minHeight: Theme.minHitTarget)
                        .background(on ? Theme.ink : .clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("gear.view.\(option.rawValue)")
                .accessibilityAddTraits(on ? .isSelected : [])
                // M29-04: each choice says whether it is the one chosen.
                .accessibilityValue(on ? "chosen" : "not chosen")
            }
        }
        .overlay(Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Gear list")
    }
}

/// One camera or lens: the tick, its icon, its name and second line, its photos and when it was
/// last used. The whole row is the tick's click target.
private struct GearRow: View {
    let row: GearList.Row
    let lensBrand: String?
    let today: Day
    /// M29-02: today's pick (at Another's step): its name in the accent, as the strip marks
    /// the chosen place.
    var isPick = false
    let toggle: () -> Void
    @State private var hovered = false
    @Environment(\.accentColors) private var accent

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                TickBox(ticked: row.ticked)
                GearIcon(row: row, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.label).displayText(20).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(isPick ? accent.accent : Theme.ink)
                    if let second = secondLine {
                        Text(second).font(Typography.body(12)).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(row.photos.formatted()).font(Typography.display(22)).monospacedDigit()
                    Text(row.lastUsed(today: today).text).labelText(11, weight: .regular, tracking: 0.08)
                        .foregroundStyle(Theme.inkSecondary).lineLimit(1).fixedSize()
                }
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
            .background(hovered ? Theme.rule : .clear)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        // M29-04: one element, the Button's own, so its press toggles the tick (M29-00c).
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.spoken(lensBrand: lensBrand, today: today, isPick: isPick))
        .accessibilityIdentifier("gear.row")
        .accessibilityValue(row.tickedValue)
    }

    private var secondLine: String? { row.secondLine(lensBrand: lensBrand) }
}

/// The Saved list's tick mark in a ruled box.
private struct TickBox: View {
    let ticked: Bool

    var body: some View {
        Text(ticked ? "✓" : "").font(Typography.body(13, weight: .semibold))
            .frame(width: 18, height: 18)
            .overlay(Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth))
    }
}

/// The icon the Cameras or Lenses list draws for the gear.
///
/// M30-00d: a lens is the outline the list draws, with the camera glyphs' line weight at every
/// size (1.4 in the glyph's 24-unit box, which `GlyphView` scales with the size). M28 scaled the
/// weight by the size a second time, so at the panel's 112 points the lines ran together into
/// a solid block.
struct GearIcon: View {
    let row: GearList.Row
    let size: CGFloat
    var color: Color = Theme.ink

    var body: some View {
        switch row.kind {
        case .camera:
            DeviceIcon(deviceClass: CleanUp.deviceClass(cameraKey: row.name), brand: CleanUp.splitCameraKey(row.name).brand,
                       size: size, color: color)
        case .lens:
            GlyphView(glyph: Glyph.forLens(row.name, isPhone: false) ?? .prime, size: size, lineWidth: 1.4, color: color)
        }
    }
}

// MARK: Take out today

private struct TakeOutPanel: View {
    let gear: GearModel
    let lensBrands: [String: String]
    let emptyReason: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // M29-04: the panel reads as one element, its label starting "Take out today".
            Text("Take out today").labelText(12, tracking: 0.16).foregroundStyle(Theme.panelInkSecondary)
                .accessibilityHidden(true)
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            HStack(alignment: .bottom) {
                Text(String(format: "%02d", StripPlace.gear.number)).font(Typography.display(44)).accessibilityHidden(true)
                Spacer()
                if gear.pick != nil {
                    if let position = gear.position {
                        // Another says where it is: the count is not read twice.
                        Text(position).labelText(12, weight: .regular, tracking: 0.12).foregroundStyle(Theme.panelInkSecondary)
                            .accessibilityHidden(true)
                    }
                    Button { gear.another() } label: {
                        Text("Another").labelText(12, tracking: 0.1)
                            .padding(.horizontal, 16)
                            .frame(minHeight: Theme.minHitTarget)
                            .overlay(Rectangle().stroke(Theme.panelInk, lineWidth: Theme.ruleWidth))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(gear.position == nil)
                    .accessibilityLabel(gear.anotherSpoken ?? "Another")
                    .accessibilityIdentifier("gear.another")
                }
            }
        }
        .foregroundStyle(Theme.panelInk)
        .padding(24)
        // M30b-00: the panel is the size it is offered, whatever is on it. With only a maximum
        // this frame took the larger of the offer and its content, so a pick's name on two
        // lines made the panel taller than its place; centred on that place, it covered the
        // strip and ran off the window. Its content now fits instead (`pickView`).
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .background(Theme.panel)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("gear.panel")
    }

    @ViewBuilder private var content: some View {
        switch gear.takeOut {
        case nil:
            Text("Counting…").labelText().foregroundStyle(Theme.panelInkSecondary)
                .accessibilityLabel("Take out today: counting")
        case .pick?:
            if let row = gear.pick { pickView(row) }
        case .noCameraDetails?:
            message(emptyReason)
        case let other?:
            message(other.message ?? "")
        }
    }

    /// M30b-00: the pick fits the panel at every window size, whatever its name. The name's
    /// display type steps down until the name is on at most two lines and everything fits; then
    /// the icon gets smaller, the name starting again from the largest step; at the smallest
    /// icon and step the name is cut in the middle of its second line. Nothing else changes size.
    private func pickView(_ row: GearList.Row) -> some View {
        ViewThatFits(in: .vertical) {
            ForEach(PickFit.candidates, id: \.self) { fit in
                pickLayout(row, fit)
            }
            pickLayout(row, PickFit.cut)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Take out today: \([row.label, row.secondLine(lensBrand: lensBrands[row.name])].compactMap { $0 }.joined(separator: ", ")), \(row.lastUsed(today: gear.today).spoken), \(row.facts(mostly: gear.mostly(for: row)))"
                            + (gear.years(for: row).map { ", photos every year from \($0.first) to \($0.last)" } ?? ""))
        .accessibilityIdentifier("gear.pick")
    }

    private func pickLayout(_ row: GearList.Row, _ fit: PickFit) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            GearIcon(row: row, size: fit.icon, color: Theme.panelInk)
            VStack(alignment: .leading, spacing: 4) {
                PickName(text: row.label, size: fit.name, cut: fit.cuts)
                    .accessibilityIdentifier("gear.pickName")
                // M29-00f: whose it is, as its list row says under its name.
                if let second = row.secondLine(lensBrand: lensBrands[row.name]) {
                    Text(second).font(Typography.body(16)).foregroundStyle(Theme.panelInkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("gear.pickSecondLine")
                }
            }
            // M29-00f: a year reads "Last used in 2017".
            Text(row.lastUsed(today: gear.today).panelText).labelText(14, tracking: 0.12)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("gear.lastUsed")
            GearFacts(row: row, mostly: gear.mostly(for: row))
            if let years = gear.years(for: row) {
                GearYearsRow(years: years).padding(.top, 4)
            }
        }
        #if DEBUG
        .onAppear { PickFit.shown = fit }
        .onChange(of: row.id) { PickFit.shown = fit }
        #endif
    }

    private func message(_ text: String) -> some View {
        VStack(spacing: 12) {
            GlyphView(glyph: .crosshair, size: 44, lineWidth: 1.5, color: Theme.panelInkSecondary)
            Text(text).font(Typography.body(16)).foregroundStyle(Theme.panelInk)
                .multilineTextAlignment(.center).frame(maxWidth: 360)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Take out today: \(text)")
        .accessibilityIdentifier("gear.message")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// M30b-00: one way to draw the pick: its icon's size, its name's display type, and whether the
/// name may be cut. The steps run from the design's 64 points down to 32, the headline's smallest.
struct PickFit: Hashable {
    let icon: CGFloat
    let name: CGFloat
    var cuts = false

    static let nameSteps: [CGFloat] = [64, 56, 48, 40, 32]
    static let iconSteps: [CGFloat] = [112, 88, 64]
    /// Every icon size with every step, largest first: the type steps down before the icon does.
    static let candidates: [PickFit] = iconSteps.flatMap { icon in nameSteps.map { PickFit(icon: icon, name: $0) } }
    /// When nothing else fits: the smallest of both, the name cut in the middle of its second line.
    static let cut = PickFit(icon: iconSteps.last!, name: nameSteps.last!, cuts: true)

    #if DEBUG
    /// The way the pick was last drawn, for the checks and renders.
    @MainActor static var shown: PickFit?
    #endif
}

/// The pick's name in the display type (M36-04: and a lens page's). Uncut, it says it does not fit (an endless height) when
/// it takes more than two lines at the width offered, so `ViewThatFits` passes over that step.
struct PickName: View {
    let text: String
    let size: CGFloat
    let cut: Bool

    var body: some View {
        if cut {
            Text(text).displayText(size).lineLimit(2).truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            AtMostTwoLines {
                Text(text).displayText(size).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Lays out its one view as it is, but measures it as endlessly tall when, at the width offered,
/// it is more than two of its own lines tall.
struct AtMostTwoLines: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let text = subviews.first else { return .zero }
        let line = text.sizeThatFits(.unspecified).height
        let size = text.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return size.height > line * 2.5 ? CGSize(width: size.width, height: 1_000_000) : size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// M29-01: "5,590 photos since 2001 · mostly with XF23mmF2 R WR" on one line; where that does
/// not fit, "mostly …" on a line of its own. No word broken, nothing cut.
private struct GearFacts: View {
    let row: GearList.Row
    let mostly: GearPartner?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(row.facts(mostly: mostly)).lineLimit(1).fixedSize()
            VStack(alignment: .leading, spacing: 2) {
                Text(row.photosSince).lineLimit(1).fixedSize()
                if let mostly {
                    Text(mostly.text).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("gear.mostly")
                }
            }
        }
        .font(Typography.body(16)).foregroundStyle(Theme.panelInkSecondary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("gear.facts")
    }
}

/// M29-01: the pick's years, a cell a year from its first to the source's newest, in Over time's
/// four fills on the row's own scale, a dot for a year with none; the first and last year under
/// its ends.
private struct GearYearsRow: View {
    let years: GearYears
    @Environment(\.accentColors) private var accent

    /// Cells are no wider than this, so a few years do not make blocks.
    static let widest: CGFloat = 28
    static let height: CGFloat = 18

    var body: some View {
        let ramp = ChartPalette.ramp(accent)
        GeometryReader { geometry in
            let column = min(Self.widest, geometry.size.width / CGFloat(years.counts.count))
            let width = column * CGFloat(years.counts.count)
            VStack(alignment: .leading, spacing: 4) {
                Canvas { context, _ in
                    for (index, level) in years.levels.enumerated() {
                        let cell = CGRect(x: CGFloat(index) * column, y: 0, width: column - OverTimeChart.gap, height: Self.height)
                        if level > 0 {
                            context.fill(Path(cell), with: .color(ramp[min(level, ramp.count) - 1]))
                        } else {
                            // An empty year: the panel, with Over time's small dot.
                            let dot = min(3, cell.width / 3, cell.height / 3)
                            context.fill(Path(ellipseIn: CGRect(x: cell.midX - dot / 2, y: cell.midY - dot / 2, width: dot, height: dot)),
                                         with: .color(Theme.gridLine))
                        }
                    }
                }
                .frame(width: width, height: Self.height)
                HStack(spacing: 8) {
                    Text(String(years.first))
                    Spacer(minLength: 0)
                    if years.last != years.first { Text(String(years.last)) }
                }
                .font(Typography.body(12)).foregroundStyle(Theme.panelInkSecondary)
                .frame(width: max(width, 80))
            }
        }
        .frame(height: Self.height + 4 + 16)
        .accessibilityElement()
        .accessibilityLabel("Photos each year, \(years.first) to \(years.last)")
        .accessibilityIdentifier("gear.years")
    }
}
