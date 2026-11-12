import CoreText
import SwiftUI

/// Type from tokens.json: Anton for headlines, names and numbers; Playfair
/// Display Italic for the small line above a headline; the system font for
/// body text and labels. Both display fonts are bundled (SIL Open Font
/// Licence, texts in `Fonts/`).
enum Typography {
    static let displayFontName = "Anton-Regular"
    static let serifFontName = "PlayfairDisplay-Italic"

    /// Registers the bundled fonts for this process. Call once at launch.
    static func registerFonts() {
        for name in ["Anton-Regular", "PlayfairDisplay-Italic"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else {
                assertionFailure("missing font \(name).ttf")
                continue
            }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    /// Heavy condensed capitals. Callers upper-case the text.
    static func display(_ size: CGFloat) -> Font { .custom(displayFontName, fixedSize: size) }

    /// The italic line above a headline.
    static func serif(_ size: CGFloat) -> Font { .custom(serifFontName, fixedSize: size) }

    static func body(_ size: CGFloat = 14, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

extension View {
    /// Anton, upper case.
    func displayText(_ size: CGFloat) -> some View {
        font(Typography.display(size)).textCase(.uppercase)
    }

    /// Anton as a headline with the boards' tight line height (0.95): the
    /// font's own line box is about half as tall again, so trim it.
    func headlineText(_ size: CGFloat) -> some View {
        displayText(size).padding(.vertical, -size * 0.2)
    }

    /// Small labels: system font, upper case, tracked by `tracking` em.
    func labelText(_ size: CGFloat = 12, weight: Font.Weight = .semibold, tracking: CGFloat = 0.1) -> some View {
        font(Typography.body(size, weight: weight)).textCase(.uppercase).tracking(size * tracking)
    }
}
