import AppKit
import SwiftUI

/// Settings: theme and accent on the left, as in `design/boards/Appearance.dc.html`;
/// the preview on the right with Reset (M6-04) and About (M12-02) under it (M8-02).
/// 1.0.0 has the Dark theme only.
struct SettingsView: View {
    @Bindable var appearance: Appearance
    var back: () -> Void = {}
    /// Forgets everything Album Aster keeps; the window then shows the empty first run.
    var reset: () async -> Void = {}
    /// Scroll the settings column when it is taller than the window; off for rendered screenshots.
    var scrolls = true
    /// "Photos on library tiles" (M15-05): whether it is on, and how to change it.
    var tilePhotosOn = true
    var setTilePhotos: (Bool) -> Void = { _ in }

    @Environment(\.accentColors) private var accent
    @State private var confirmingReset = false
    @State private var resetting = false
    @State private var showingAcknowledgements = false

    static let privacyLine = "Nothing leaves this Mac"

    /// "Version 1.0.0 (8)", from the app's Info.plist; the direct build adds
    /// " · Direct download" (M13-02).
    static var versionLine: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        let line = "Version \(version) (\(build))"
        guard let suffix = Distribution.current.aboutSuffix else { return line }
        return "\(line) · \(suffix)"
    }

    static let resetTitle = "Reset Album Aster?"
    static let resetMessage = """
        This removes everything Album Aster keeps on this Mac: all sources, all scan data, \
        the photos saved for the tiles, the saved permissions for your Lightroom library and folders, \
        your appearance choices, and the cameras and lenses you ticked in My gear.

        Nothing in any library or folder is touched. The macOS Photos permission stays; \
        you can change it in System Settings › Privacy & Security › Photos.
        """

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Button(action: back) {
                    HStack(spacing: 8) {
                        Text("←").accessibilityHidden(true)
                        Text("Sources")
                    }
                    .labelText(13, tracking: 0.1)
                    .frame(minHeight: Theme.minHitTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("back")
                Spacer()
                Text("Settings").displayText(20).tracking(0.8)
                    .accessibilityIdentifier("settings.title")
            }
            HStack(alignment: .top, spacing: 32) {
                Group {
                    if scrolls {
                        ScrollView(.vertical) { settings.padding(.bottom, 4) }.scrollIndicators(.automatic)
                    } else {
                        settings
                    }
                }
                .frame(width: 470)
                // Reset and About sit under the preview, so all four sections show
                // without scrolling even in the smallest window (M8-02, M12-02).
                VStack(alignment: .leading, spacing: 22) {
                    AppearancePreview(themeName: "Dark", accentName: appearance.accentChoice.name)
                    resetSection
                    aboutSection
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(EdgeInsets(top: 24, leading: 36, bottom: 24, trailing: 36))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.ground)
        .foregroundStyle(Theme.ink)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Make it").font(Typography.serif(28)).padding(.bottom, 6)
                Text("Yours").headlineText(96).foregroundStyle(accent.accent)
            }
            // 1.0.0 has the Dark theme only; Paper and Auto are not shown until they exist.
            // M15-05: the tiles switch shares Theme's row, so Settings still fits the smallest window.
            HStack(alignment: .top, spacing: 10) {
                section("01 Theme") {
                    ThemeOption(name: "Dark", selected: true, available: true)
                }
                .frame(width: (470 - 20) / 3)
                section("02 Tiles") {
                    Toggle("Photos on library tiles", isOn: Binding(get: { tilePhotosOn }, set: { setTilePhotos($0) }))
                        .toggleStyle(OptionSwitchStyle())
                        .help("Shows a few of each library's photos on its tile. Off shows the icons and deletes the saved photos.")
                        .accessibilityIdentifier("tilePhotos.switch")
                }
            }
            section("03 Accent") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(AccentPreset.allCases, id: \.self) { preset in
                        AccentOption(name: preset.name, rgb: preset.rgb, selected: appearance.accentChoice == .preset(preset)) {
                            appearance.accentChoice = .preset(preset)
                        }
                    }
                    CustomAccentOption(appearance: appearance)
                }
                Text("The accent colours headings, the selected statistic, main buttons and the largest series in every chart.")
                    .font(Typography.body(13)).foregroundStyle(Theme.inkSecondary).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var resetSection: some View {
        section("04 Reset") {
            HStack(alignment: .center, spacing: 24) {
                Text("Removes all sources, scan data, tile photos, saved folder and library permissions and appearance choices. Nothing in your libraries or folders is touched.")
                    .font(Typography.body(13)).foregroundStyle(Theme.inkSecondary).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TileButton(resetting ? "Resetting…" : "Reset Album Aster", style: .outline) { confirmingReset = true }
                    .frame(width: 240)
                    .disabled(resetting)
                    .accessibilityIdentifier("reset")
            }
        }
        .alert(Self.resetTitle, isPresented: $confirmingReset) {
            Button("Reset", role: .destructive) {
                resetting = true
                Task {
                    await reset()
                    resetting = false
                }
            }
            .accessibilityIdentifier("reset.confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(Self.resetMessage)
        }
    }

    private var aboutSection: some View {
        section("05 About") {
            HStack(alignment: .center, spacing: 24) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text("Album Aster · \(Self.versionLine)").accessibilityIdentifier("about.version")
                        // M23-03: the Direct build only, beside the version: opens the website.
                        if let page = Distribution.current.updatesPage {
                            Button("Check for updates") { NSWorkspace.shared.open(page) }
                                .buttonStyle(.link)
                                .foregroundStyle(accent.accent)
                                .help("Opens albumaster.com, which states the current version")
                                .accessibilityIdentifier("about.checkForUpdates")
                        }
                    }
                    Text(Self.privacyLine).foregroundStyle(Theme.inkSecondary).accessibilityIdentifier("about.privacy")
                }
                .font(Typography.body(13)).lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                TileButton("Acknowledgements", style: .outline) { showingAcknowledgements = true }
                    .frame(width: 240)
                    .accessibilityIdentifier("acknowledgements.open")
            }
        }
        .sheet(isPresented: $showingAcknowledgements) {
            AcknowledgementsSheet { showingAcknowledgements = false }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).displayText(20)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.ink).frame(height: Theme.ruleWidth) }
            content()
        }
    }
}

/// A switch drawn like the options around it: the label, then Off and On,
/// the one in force filled (M15-05).
private struct OptionSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 10) {
                configuration.label.font(Typography.body(14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    part("Off", on: !configuration.isOn)
                    part("On", on: configuration.isOn)
                }
                .overlay(Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth))
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity, minHeight: 52)
            .overlay(Rectangle().stroke(Theme.mutedBorder, lineWidth: Theme.ruleWidth))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement()
        .accessibilityLabel(Text("Photos on library tiles"))
        .accessibilityValue(configuration.isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }

    private func part(_ title: String, on: Bool) -> some View {
        Text(title).labelText(11, tracking: 0.1)
            .foregroundStyle(on ? Theme.panelInk : Theme.ink)
            .frame(width: 40, height: 30)
            .background(on ? Theme.panel : .clear)
    }
}

private struct ThemeOption: View {
    let name: String
    let selected: Bool
    let available: Bool

    var body: some View {
        Text(name).displayText(17).tracking(0.5)
            .foregroundStyle(selected ? Theme.panelInk : Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(selected ? Theme.panel : .clear)
            .overlay { if !selected { Rectangle().stroke(Theme.mutedBorder, lineWidth: Theme.ruleWidth) } }
            .opacity(available ? 1 : 0.4)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityHint(available ? "" : "Not available yet")
    }
}

private struct AccentOption: View {
    let name: String
    let rgb: RGB
    let selected: Bool
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 10) {
                Rectangle().fill(rgb.color).frame(width: 22, height: 22)
                    .overlay(Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth))
                Text(name).displayText(17).tracking(0.5)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 52)
            .overlay(Rectangle().stroke(selected ? rgb.color : Theme.mutedBorder, lineWidth: selected ? 2.5 : Theme.ruleWidth))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("accent.\(name)")
    }
}

/// The custom colour, after the presets: opens the system colour panel.
private struct CustomAccentOption: View {
    @Bindable var appearance: Appearance
    @State private var picking = false

    private var custom: RGB? {
        if case .custom(let rgb) = appearance.accentChoice { rgb } else { nil }
    }

    var body: some View {
        AccentOption(name: "Custom", rgb: custom ?? RGB(hex: 0x55524C), selected: custom != nil) { picking = true }
            .popover(isPresented: $picking, arrowEdge: .bottom) {
                ColorPicker("Custom accent", selection: Binding(
                    get: { appearance.colors.accent },
                    set: { color in
                        if let rgb = RGB(color) { appearance.accentChoice = .custom(rgb) }
                    }
                ), supportsOpacity: false)
                .padding(16)
            }
    }
}

extension RGB {
    init?(_ color: Color) {
        guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        self.init(red: srgb.redComponent, green: srgb.greenComponent, blue: srgb.blueComponent)
    }
}

/// The preview panel: a sample donut, headline and button in the chosen accent.
private struct AppearancePreview: View {
    let themeName: String
    let accentName: String
    @Environment(\.accentColors) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("Preview")
                Spacer()
                Text("\(themeName) · \(accentName)")
            }
            .labelText(12, weight: .regular, tracking: 0.12)
            Spacer(minLength: 0)
            HStack(spacing: 28) {
                SampleDonut().aspectRatio(1, contentMode: .fit).frame(minWidth: 150, maxWidth: 220, minHeight: 150, maxHeight: 220)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Photos by").font(Typography.serif(24)).padding(.bottom, 4)
                    Text("Lens").headlineText(72).foregroundStyle(accent.accent)
                    TileButton("Scan", style: .accent) {}
                        .fixedSize()
                        .padding(.top, 14)
                }
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                GlyphView(glyph: .crosshair, size: 36, lineWidth: 1.8)
                Spacer()
                Text("Applies everywhere at once").labelText(12, weight: .regular, tracking: 0.12)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth))
    }
}

/// Three-slice donut from the board: accent 41.5%, ink 27.5%, neutral 29.5%.
private struct SampleDonut: View {
    @Environment(\.accentColors) private var accent

    var body: some View {
        Canvas { context, size in
            let lineWidth = size.width * 0.21
            let radius = (size.width - lineWidth) / 2
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let slices: [(Double, Double, Color)] = [
                (0, 0.415, accent.accent), (0.42, 0.695, Theme.ink), (0.70, 0.995, Theme.dashedBorder),
            ]
            for (start, end, color) in slices {
                var arc = Path()
                arc.addArc(center: center, radius: radius,
                           startAngle: .degrees(-90 + start * 360), endAngle: .degrees(-90 + end * 360), clockwise: false)
                context.stroke(arc, with: .color(color), lineWidth: lineWidth)
            }
        }
        .accessibilityLabel("Sample donut chart in the chosen accent")
    }
}
