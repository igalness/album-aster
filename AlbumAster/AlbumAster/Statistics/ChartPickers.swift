import AsterCore
import SwiftUI

/// "All lenses" or one lens of the source, as in StatsBar.dc.html. A plain
/// button opening a list, so it draws the same on screen and in a rendered image.
struct LensPicker: View {
    let model: StatisticsModel
    /// The label beside the button instead of above it, at short window heights (M15-00).
    var inline = false
    @FocusState private var listFocused: Bool

    var body: some View {
        let layout = inline ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        layout {
            Text("Lens").labelText(12, weight: .regular, tracking: 0.12).foregroundStyle(Theme.inkSecondary)
            Button { model.lensListOpen.toggle() } label: {
                HStack {
                    Text(model.lens ?? "All lenses").font(Typography.body(14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text("▾").font(Typography.body(13)).accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: Theme.minHitTarget)
                .overlay(Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Lens: \(model.lens ?? "All lenses")")
            .accessibilityIdentifier("lensPicker")
            // Open in the model (M17-03), so the screen's Escape closes it wherever the keys are.
            .popover(isPresented: Binding(get: { model.lensListOpen }, set: { model.lensListOpen = $0 }), arrowEdge: .bottom) { list }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                option(nil, "All lenses", count: nil)
                ForEach(model.lenses, id: \.key) { group in
                    option(group.key, group.key, count: Int(group.value))
                }
            }
        }
        .frame(width: 420, height: 420)
        .background(Theme.ground)
        // M17-03: the open list has the keys; Escape closes it, and the next Escape is the screen's.
        .focusable(interactions: .edit)
        .focusEffectDisabled()
        .focused($listFocused)
        .onAppear { listFocused = true }
        .onKeyPress(.escape) {
            model.lensListOpen = false
            return .handled
        }
    }

    private func option(_ lens: String?, _ title: String, count: Int?) -> some View {
        Button {
            model.lens = lens
            model.lensListOpen = false
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(Typography.body(13, weight: lens == model.lens ? .semibold : .regular)).lineLimit(1)
                    // M33-03: on Stops down, each lens's maximum and where it came from.
                    if model.selected.id == "stopsDown", let lens, let line = model.maximumLine(for: lens) {
                        Text(line).labelText(10, weight: .regular, tracking: 0.08).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                    }
                }
                Spacer()
                if let count { Text(count.formatted()).font(Typography.body(12)).monospacedDigit().foregroundStyle(Theme.inkSecondary) }
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(lens == model.lens ? Theme.rule : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// "Split by" on the chart panel (M19-04), drawn like Share image, opening a list in
/// the style of the lens picker: None, then the dimensions this statistic can be
/// split by. It reads "Split by Lens" with a split on. The list's open state is the
/// model's, so the screen's Escape closes it before going back.
struct SplitPicker: View {
    let model: StatisticsModel
    let statistic: Statistic
    @FocusState private var listFocused: Bool

    var body: some View {
        let split = model.split(for: statistic)
        Button { model.splitListOpen.toggle() } label: {
            HStack(spacing: 8) {
                Text(split.map { "Split by \($0.name)" } ?? "Split by").labelText(12, tracking: 0.1)
                Text("▾").font(Typography.body(12)).accessibilityHidden(true)
            }
            .foregroundStyle(Theme.panelInk)
            .padding(.horizontal, 14)
            .frame(minHeight: Theme.minHitTarget)
            .overlay(Rectangle().stroke(Theme.panelInk, lineWidth: Theme.ruleWidth))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Divide each bar by a second dimension")
        // M20-05: VoiceOver reads the control and its current choice.
        .accessibilityLabel("Split by")
        .accessibilityValue(split?.name ?? "None")
        .accessibilityIdentifier("statistics.split")
        .popover(isPresented: Binding(get: { model.splitListOpen }, set: { model.splitListOpen = $0 }), arrowEdge: .bottom) { list }
        // Where the panel draws the list open in a rendered screenshot.
        .anchorPreference(key: SplitButtonBounds.self, value: .bounds) { $0 }
    }

    private var list: some View {
        options
        // The open list has the keys; Escape closes it, and the next Escape is the screen's.
        .focusable(interactions: .edit)
        .focusEffectDisabled()
        .focused($listFocused)
        .onAppear { listFocused = true }
        .onKeyPress(.escape) {
            model.splitListOpen = false
            return .handled
        }
    }

    /// None, then the statistic's splits.
    var options: some View {
        VStack(alignment: .leading, spacing: 0) {
            option(nil, "None")
            ForEach(statistic.splits) { split in option(split, split.name) }
        }
        .frame(width: 220)
        .padding(.vertical, 6)
        .background(Theme.ground)
    }

    /// Rendered screenshots: the list as the popover shows it, under the button at `bounds`.
    static func drawnOpen(model: StatisticsModel, statistic: Statistic, under bounds: CGRect) -> some View {
        SplitPicker(model: model, statistic: statistic).options
            .overlay(Rectangle().stroke(Theme.rule, lineWidth: 1))
            .shadow(radius: 8)
            .fixedSize()
            .offset(x: bounds.minX, y: bounds.maxY + 8)
    }

    private func option(_ split: Split?, _ title: String) -> some View {
        let on = model.split(for: statistic) == split
        return Button { model.setSplit(split, for: statistic) } label: {
            HStack {
                Text(title).font(Typography.body(13, weight: on ? .semibold : .regular))
                Spacer()
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(on ? Theme.rule : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("split.\(split?.id ?? "none")")
    }
}

extension EnvironmentValues {
    /// Rendered screenshots: the Split by list shown open (M19-05), as a popover cannot be.
    @Entry var splitListDrawnOpen = false
}

/// The Split by button's bounds, for drawing its list open in a rendered screenshot.
struct SplitButtonBounds: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}
