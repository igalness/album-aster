import AsterCore
import SwiftUI

/// A glyph's path data as a SwiftUI shape, scaled to fill its frame.
struct GlyphShape: Shape {
    let glyph: Glyph

    private static let cache: [Glyph: [GlyphSegment]] = Dictionary(
        uniqueKeysWithValues: Glyph.allCases.map { ($0, (try? SVGPath.parse($0.pathData)) ?? []) }
    )

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / glyph.viewBox
        let dx = rect.midX - glyph.viewBox * scale / 2, dy = rect.midY - glyph.viewBox * scale / 2
        func point(_ p: GlyphPoint) -> CGPoint { CGPoint(x: dx + p.x * scale, y: dy + p.y * scale) }
        var path = Path()
        for segment in Self.cache[glyph] ?? [] {
            switch segment {
            case .move(let p): path.move(to: point(p))
            case .line(let p): path.addLine(to: point(p))
            case .cubic(let a, let b, let c): path.addCurve(to: point(c), control1: point(a), control2: point(b))
            case .close: path.closeSubpath()
            }
        }
        return path
    }
}

/// A stroked glyph. `lineWidth` is in the glyph's own units (icons.json:
/// 1.4 to 1.5 on a 24-unit box), so it scales with the size.
struct GlyphView: View {
    let glyph: Glyph
    var size: CGFloat = 24
    var lineWidth: CGFloat = 1.5
    var color: Color = Theme.ink

    var body: some View {
        GlyphShape(glyph: glyph)
            .stroke(color, style: StrokeStyle(
                lineWidth: lineWidth * size / glyph.viewBox, lineCap: .round, lineJoin: .round
            ))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The icon for a camera: Apple's system symbol for iPhones and iPads, the
/// app's own glyph for everything else.
struct DeviceIcon: View {
    let deviceClass: DeviceClass
    let brand: String?
    var size: CGFloat = 28
    var color: Color = Theme.ink

    var body: some View {
        if let symbol = Glyph.systemSymbol(for: deviceClass, brand: brand) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.72, weight: .light))
                .foregroundStyle(color)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            GlyphView(glyph: Glyph.forDevice(deviceClass), size: size, lineWidth: 1.4, color: color)
        }
    }
}

/// The Album Aster mark from the boards: eight petals in the accent around a paper centre.
struct AsterMark: View {
    var size: CGFloat = 26
    @Environment(\.accentColors) private var accent

    var body: some View {
        Canvas { context, canvasSize in
            let s = canvasSize.width / 24
            let center = CGPoint(x: 12 * s, y: 12 * s)
            for index in 0..<8 {
                let petal = Path(ellipseIn: CGRect(x: -1.6 * s, y: -4 * s, width: 3.2 * s, height: 8 * s))
                let transform = CGAffineTransform(translationX: center.x, y: center.y)
                    .rotated(by: Double(index) * .pi / 4)
                    .translatedBy(x: 0, y: -7 * s)
                context.fill(petal.applying(transform), with: .color(accent.accent))
            }
            context.fill(Path(ellipseIn: CGRect(x: 9 * s, y: 9 * s, width: 6 * s, height: 6 * s)), with: .color(Theme.ink))
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Album Aster")
    }
}
