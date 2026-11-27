import AppKit
import SwiftUI

/// Draws a view to an image off screen (M16-02). The share image is drawn
/// with it, and so are the review and store screenshots (`ScreenRenderer`,
/// Debug only), so the card and the screens come from the same code.
@MainActor
enum OffscreenRenderer {
    /// `view` at `size` points, `scale` pixels per point, in the dark look with `accent`.
    /// Top-aligned: a view taller than `size` shows its top, as a window does before scrolling.
    static func cgImage(_ view: some View, size: CGSize, scale: CGFloat, accent: AccentColors) -> CGImage? {
        let content = view
            .environment(\.accentColors, accent)
            .environment(\.colorScheme, .dark)
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipped()
        let renderer = ImageRenderer(content: content)
        renderer.scale = scale
        return renderer.cgImage
    }

    /// The same, as PNG data.
    static func png(_ view: some View, size: CGSize, scale: CGFloat, accent: AccentColors) -> Data? {
        cgImage(view, size: size, scale: scale, accent: accent).flatMap(png)
    }

    static func png(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
