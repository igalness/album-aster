import SwiftUI

/// M12-02: what Album Aster is built with, and each licence in full.
/// The licence texts come from files bundled with the app, so they are
/// exactly what ships with the code and fonts.
struct Acknowledgement: Identifiable {
    let name: String
    /// What it is in the app, e.g. "Database library".
    let role: String
    let licence: String
    /// The full notice or licence text.
    let text: String

    var id: String { name }

    static let all: [Acknowledgement] = [
        Acknowledgement(name: "GRDB", role: "Database library", licence: "MIT License",
                        text: bundled("GRDB-LICENSE")),
        Acknowledgement(name: "Anton", role: "Display typeface", licence: "SIL Open Font License 1.1",
                        text: bundled("Anton-OFL")),
        Acknowledgement(name: "Playfair Display", role: "Italic typeface", licence: "SIL Open Font License 1.1",
                        text: bundled("PlayfairDisplay-OFL")),
        Acknowledgement(name: "Natural Earth", role: "Country borders", licence: "Public domain",
                        text: """
                            Natural Earth 1:50m Admin 0 Countries, used on this Mac to find the country \
                            a photo was taken in.

                            Natural Earth map data is in the public domain: no permission is needed to use it.

                            Made with Natural Earth. Free vector and raster map data at naturalearthdata.com.
                            """),
    ]

    /// A text file bundled with the app; empty if missing, which a test catches.
    static func bundled(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct AcknowledgementsSheet: View {
    let done: () -> Void
    /// Scroll the list; off for rendered screenshots, which cannot draw a scroll view.
    var scrolls = true
    @Environment(\.accentColors) private var accent

    static let title = "Acknowledgements"
    static let size = CGSize(width: 640, height: 560)

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            Rectangle().fill(accent.accent).frame(width: 6)
            VStack(alignment: .leading, spacing: 14) {
                Text(Self.title).displayText(24).foregroundStyle(accent.accent)
                    .accessibilityIdentifier("acknowledgements.title")
                if scrolls {
                    ScrollView(.vertical) { list }.scrollIndicators(.automatic)
                } else {
                    Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).overlay(alignment: .top) { list }.clipped()
                }
                HStack {
                    Spacer(minLength: 0)
                    TileButton("Done", style: .accent, action: done).fixedSize()
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("acknowledgements.done")
                }
                // Escape closes too.
                .background { Button("", action: done).keyboardShortcut(.cancelAction).hidden() }
            }
            .padding(.vertical, 22)
        }
        .padding(.trailing, 24)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Theme.ground)
        .foregroundStyle(Theme.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("acknowledgements")
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 26) {
            ForEach(Acknowledgement.all) { entry($0) }
        }
        .padding(.trailing, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func entry(_ item: Acknowledgement) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.name).displayText(18)
                    .accessibilityIdentifier("acknowledgement.\(item.name)")
                Spacer()
                Text("\(item.role) · \(item.licence)").labelText(11, weight: .regular, tracking: 0.12)
                    .foregroundStyle(Theme.inkSecondary)
            }
            .padding(.bottom, 4)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1).offset(y: 2) }
            Text(item.text)
                .font(Typography.body(12)).foregroundStyle(Theme.inkSecondary).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}
