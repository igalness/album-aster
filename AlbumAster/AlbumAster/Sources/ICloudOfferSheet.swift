import AsterCore
import SwiftUI

/// M11-02: offered unasked after a first Apple Photos scan when the quick
/// estimate finds many originals in iCloud only. Styled like a notice: accent
/// rule, title in the accent, the two lines, then the two buttons.
struct ICloudOfferSheet: View {
    let offer: Library.ICloudOffer
    let choose: () -> Void
    let notNow: () -> Void

    @Environment(\.accentColors) private var accent

    static let title = "Camera details from iCloud"

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            Rectangle().fill(accent.accent).frame(width: 6)
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    GlyphView(glyph: .applePhotos, size: 26, lineWidth: 1.5)
                    Text(Self.title).displayText(24).foregroundStyle(accent.accent)
                        .accessibilityIdentifier("iCloudOffer.title")
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(Self.firstLine(offer.estimate))
                    Text("Pick your Photos library file and Album Aster reads their camera details from it, without changing anything.")
                }
                .font(Typography.body(14)).foregroundStyle(Theme.ink)
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    TileButton("Not now", style: .outline, action: notNow).fixedSize()
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("iCloudOffer.notNow")
                    TileButton("Choose Photos Library", style: .accent, action: choose).fixedSize()
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("iCloudOffer.choose")
                }
                .padding(.top, 4)
            }
            .padding(.vertical, 22)
        }
        .padding(.trailing, 24)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.ground)
        .foregroundStyle(Theme.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("iCloudOffer")
    }

    /// "About 93% of your originals are in iCloud, not on this Mac. …", rounded
    /// to the nearest 5% under 90, since it comes from a sample.
    static func firstLine(_ estimate: ICloudEstimate) -> String {
        let percent = estimate.notLocalShare * 100
        let shown = percent >= 90 ? Int(percent.rounded(.down)) : Int((percent / 5).rounded()) * 5
        let share = shown >= 50 ? "Most of your originals, about \(shown)%," : "About \(shown)% of your originals"
        return "\(share) are in iCloud, not on this Mac, and Album Aster never downloads them."
    }
}
