import AppKit
import SwiftUI

/// How large a label is drawn, without drawing it (M37-07): a line of `labelText`, in capitals.
/// SwiftUI lays such a line out at AppKit's size rounded up to whole points; `-checkSplitForms`
/// holds the two together.
struct LabelMeasure {
    let size: CGFloat
    var weight: NSFont.Weight = .regular
    var tracking: CGFloat = 0.08

    func width(_ text: String) -> CGFloat { measured(text).width.rounded(.up) }
    var height: CGFloat { measured("A").height.rounded(.up) }

    private func measured(_ text: String) -> CGSize {
        (text.uppercased(with: .current) as NSString)
            .size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .kern: size * tracking])
    }
}
