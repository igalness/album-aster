import AppKit
import SwiftUI

/// The Share image sheet (M16-03): a preview of the card and three ways out.
/// Copy puts the PNG on the clipboard; Share opens the macOS share menu; the
/// preview itself drags out as a PNG file. Done and Escape close it.
struct ShareImageSheet: View {
    let share: ShareImage
    let done: () -> Void

    @State private var copied = false

    /// The preview's size in points: the card at a quarter of its 2400 × 1800 pixels, less a little.
    static let previewSize = CGSize(width: 560, height: 420)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Share image").displayText(26)
                Spacer()
                Text("2400 × 1800 · PNG").labelText(11, weight: .regular, tracking: 0.12).foregroundStyle(Theme.inkSecondary)
            }
            Image(nsImage: share.image)
                .resizable()
                .interpolation(.high)
                .frame(width: Self.previewSize.width, height: Self.previewSize.height)
                .overlay(Rectangle().stroke(Theme.rule, lineWidth: 1))
                .onDrag { share.dragItem() } preview: {
                    Image(nsImage: share.image).resizable().frame(width: 240, height: 180)
                }
                .help("Drag the picture to the Finder, the desktop or a browser")
                .accessibilityElement()
                .accessibilityLabel("Share image preview")
                .accessibilityIdentifier("share.preview")
            Text("Drag the picture out, copy it or share it. It names no library or folder.")
                .font(Typography.body(12)).foregroundStyle(Theme.inkSecondary)
            HStack(spacing: 10) {
                TileButton(copied ? "Copied" : "Copy", style: .accent) {
                    share.copy()
                    copied = true
                }
                .frame(width: 130)
                .accessibilityIdentifier("share.copy")
                if let url = share.fileURL {
                    ShareLink(item: url, preview: SharePreview(share.fileName, image: Image(nsImage: share.image))) {
                        Text("Share").labelText(13, tracking: 0.08)
                            .frame(maxWidth: .infinity, minHeight: Theme.minHitTarget)
                            .overlay(Rectangle().stroke(Theme.ink, lineWidth: Theme.ruleWidth))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(width: 130)
                    .accessibilityIdentifier("share.share")
                }
                Spacer()
                TileButton("Done", style: .outline, action: done)
                    .frame(width: 110)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("share.done")
            }
        }
        .padding(28)
        .frame(width: Self.previewSize.width + 56)
        .background(Theme.ground)
        .foregroundStyle(Theme.ink)
    }
}
