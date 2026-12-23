import AppKit
import AsterCore
import SwiftUI

/// The lens card (M37-04): a lens page's share image, of the other cards' size, margins and
/// footer. The lens's name, one line of facts, the range, and the page's own small charts in its
/// kind's arrangement on the paper panel. It is handed a `LensCard`, never the source.
struct LensCardView: View {
    let card: LensCard
    @Environment(\.accentColors) private var accent

    /// The card's width between its margins.
    private static let width = ShareCardView.size.width - 96

    /// The name's size and lines: one line at 56 points or above, else two from 60 down; the last
    /// size cuts the name in the middle of its second line.
    private var name: (size: CGFloat, lines: [String]) {
        func width(_ text: String, _ size: CGFloat) -> CGFloat {
            (text.uppercased() as NSString).size(withAttributes: [.font: LensPageFacts.font(size)]).width.rounded(.up)
        }
        let label = card.page.item.label
        if let size = [CGFloat(92), 84, 76, 68, 60, 56].first(where: { width(label, $0) <= Self.width }) { return (size, [label]) }
        // A phone's lens breaks at its dot alone, which is then not drawn, as on the page.
        let parts = card.page.nameParts
        if parts.count == 2, let size = [CGFloat(60), 52, 44, 38, 32].first(where: { size in parts.allSatisfy { width($0, size) <= Self.width } }) {
            return (size, parts)
        }
        let words = label.split(separator: " ").map(String.init)
        for size in [CGFloat(60), 52, 44, 38, 32] {
            // The fullest first line that leaves a second one that fits.
            for first in stride(from: words.count - 1, to: 0, by: -1) {
                let lines = [words.prefix(first).joined(separator: " "), words.dropFirst(first).joined(separator: " ")]
                if width(lines[0], size) <= Self.width { if width(lines[1], size) <= Self.width { return (size, lines) } else { break } }
            }
        }
        return (32, [label])
    }

    var body: some View {
        let name = name
        VStack(alignment: .leading, spacing: 0) {
            Text("Lens").font(Typography.serif(30)).padding(.bottom, 6)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(name.lines, id: \.self) { line in
                    Text(line).headlineText(name.size).lineLimit(name.lines.count == 1 ? 2 : 1).truncationMode(.middle)
                }
            }
            .foregroundStyle(accent.accent)
            Text(card.facts).labelText(14, tracking: 0.1).lineLimit(1).minimumScaleFactor(0.7).padding(.top, 16)
            Text(card.context).labelText(14, tracking: 0.14).foregroundStyle(Theme.inkSecondary)
                .lineLimit(1).minimumScaleFactor(0.7).padding(.top, 8)
            LensPageCharts(page: card.page, metrics: .card)
                .padding(22)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.panel)
                .padding(.top, 22)
            CardFooter().padding(.top, 20)
        }
        .padding(EdgeInsets(top: 38, leading: 48, bottom: 28, trailing: 48))
        .frame(width: ShareCardView.size.width, height: ShareCardView.size.height, alignment: .topLeading)
        .background(Theme.ground)
        .foregroundStyle(Theme.ink)
    }

    /// The card as a 2400 × 1800 PNG.
    @MainActor func png(accent: AccentColors) -> Data? {
        OffscreenRenderer.png(self, size: ShareCardView.size, scale: ShareCardView.scale, accent: accent)
    }
}
