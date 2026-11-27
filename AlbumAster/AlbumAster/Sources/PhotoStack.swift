import AsterCore
import SwiftUI

/// A source's photos on its tile (M15-04): up to three small prints, slightly
/// fanned like prints dropped on a table, with the source's glyph kept as a
/// small badge so the kind of source still reads at a glance. Hovering the
/// tile spreads them a little. With Reduce Motion nothing animates and a new
/// set replaces the old one without a cross-fade.
struct PhotoStack: View {
    let stack: TilePhotos.Stack
    let glyph: Glyph
    var spread = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The box the stack draws in, in place of the 68-point icon.
    static let size = CGSize(width: 120, height: 92)
    /// A print's long edge.
    static let printEdge: CGFloat = 70

    /// Angle (degrees) and horizontal offset of each print, back to front.
    private var fan: [(angle: Double, x: CGFloat, y: CGFloat)] {
        switch stack.images.count {
        case 3...: [(-9, -22, 2), (7, 20, -2), (-2, 0, 4)]
        case 2: [(-6, -14, 0), (5, 14, 2)]
        // All sources with photos from one source only (M16-01): a single print.
        default: [(-3, 4, 2)]
        }
    }

    var body: some View {
        let layout = fan
        let images = Array(stack.images.prefix(layout.count))
        ZStack(alignment: .bottomLeading) {
            ZStack {
                ForEach(Array(images.enumerated()), id: \.offset) { index, image in
                    let place = layout[index]
                    print(image)
                        .rotationEffect(.degrees(place.angle * (spread ? 1.5 : 1)))
                        // Spread mostly to the right, away from the tile's number and Remove.
                        .offset(x: spread ? place.x * 1.25 + 4 : place.x, y: place.y - (spread ? 2 : 0))
                }
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .id(stack.id)
            .transition(reduceMotion ? .identity : .opacity)
            badge
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: spread)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: stack.id)
        // Decoration only: clicks reach the tile and its Remove beneath.
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(images.count == 1 ? "1 photo" : "\(images.count) photos")
        .accessibilityIdentifier("tilePhotos")
    }

    /// A print: the picture on a paper margin with an ink edge.
    private func print(_ image: NSImage) -> some View {
        let ratio = image.size.height > 0 ? image.size.width / image.size.height : 1
        let size = ratio >= 1 ? CGSize(width: Self.printEdge, height: Self.printEdge / ratio)
                              : CGSize(width: Self.printEdge * ratio, height: Self.printEdge)
        return Image(nsImage: image).resizable().interpolation(.high)
            .frame(width: size.width, height: size.height)
            .padding(3)
            .background(Theme.panel)
            .overlay(Rectangle().stroke(Theme.panelInk, lineWidth: 1))
    }

    private var badge: some View {
        GlyphView(glyph: glyph, size: 18, lineWidth: 1.4, color: Theme.panelInk)
            .frame(width: 28, height: 28)
            .background(Theme.panel)
            .overlay(Rectangle().stroke(Theme.panelInk, lineWidth: 1))
            .offset(x: -2, y: 2)
            .accessibilityHidden(true)
    }
}
