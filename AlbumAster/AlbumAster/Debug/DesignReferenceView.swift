#if DEBUG
// Debug builds only.
import AsterCore
import SwiftUI

/// A reference sheet for the design foundation: every glyph, the type
/// styles and the six accent presets. Open it from Debug › Design Reference.
struct DesignReferenceView: View {
    var body: some View {
        ScrollView { DesignReferenceSheet() }
            .background(Theme.ground)
    }
}

/// The sheet's content, without scrolling, so it can also be rendered to an image.
struct DesignReferenceSheet: View {
    @Environment(\.accentColors) private var accent

    var body: some View {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Design").font(Typography.serif(28)).foregroundStyle(Theme.ink)
                    Text("Reference").displayText(84).foregroundStyle(accent.accent)
                }
                section("01 Glyphs") { glyphs }
                section("02 Type") { typeStyles }
                section("03 Accents") { accents }
            }
            .padding(36)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.ground)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).displayText(20).foregroundStyle(Theme.ink)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.ink).frame(height: Theme.ruleWidth) }
            content()
        }
    }

    private var glyphs: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
                ForEach(Glyph.allCases, id: \.self) { glyph in
                    HStack(spacing: 12) {
                        GlyphView(glyph: glyph, size: 44, lineWidth: glyph.viewBox > 24 ? 1.8 : 1.5)
                        Text(glyph.rawValue).displayText(14).foregroundStyle(Theme.ink).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .overlay(Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth))
                }
            }
            Text("iPhones and iPads use system symbols").labelText().foregroundStyle(Theme.inkSecondary)
            HStack(spacing: 24) {
                ForEach([DeviceClass.phoneModern, .phoneHomeButton, .tablet], id: \.self) { deviceClass in
                    HStack(spacing: 10) {
                        DeviceIcon(deviceClass: deviceClass, brand: "Apple", size: 44)
                        Text(Glyph.systemSymbol(for: deviceClass, brand: "Apple") ?? "")
                            .font(Typography.body(13)).foregroundStyle(Theme.inkSecondary)
                    }
                }
            }
        }
    }

    private var typeStyles: some View {
        VStack(alignment: .leading, spacing: 14) {
            sample("Display 112 · Anton") { Text("Source").displayText(112).foregroundStyle(accent.accent) }
            sample("Display 34 · Anton") { Text("Lightroom").displayText(34) }
            sample("Number 22 · Anton") { Text("10,172").font(Typography.display(22)).monospacedDigit() }
            sample("Serif 34 · Playfair Display Italic") { Text("Choose a").font(Typography.serif(34)) }
            sample("Body 14 · system") { Text("Scan a library or a folder, then open it to see how you really shoot.").font(Typography.body()) }
            sample("Label 12 · system, upper case, 0.1 em") { Text("Nothing leaves this Mac").labelText().foregroundStyle(Theme.inkSecondary) }
        }
        .foregroundStyle(Theme.ink)
    }

    private func sample(_ caption: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 20) {
            Text(caption).font(Typography.body(12)).foregroundStyle(Theme.inkSecondary).frame(width: 260, alignment: .leading)
            content()
        }
    }

    private var accents: some View {
        HStack(spacing: 10) {
            ForEach(AccentPreset.allCases, id: \.self) { preset in
                let colors = AccentColors(rgb: preset.rgb)
                VStack(alignment: .leading, spacing: 8) {
                    Rectangle().fill(colors.accent).frame(height: 64)
                        .overlay {
                            Text("Scan").labelText(13, tracking: 0.08).foregroundStyle(colors.onAccent)
                        }
                    Rectangle().fill(colors.tint.color).frame(height: 20)
                    Text(preset.name).displayText(17).foregroundStyle(Theme.ink)
                    Text(preset.rgb.hexString).font(Typography.body(12)).foregroundStyle(Theme.inkSecondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}
#endif
