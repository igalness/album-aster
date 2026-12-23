import Foundation

// M37-04: the lens card, a lens page's share image.

/// What the card says beside its small charts, from the page showing, so every number on it is the
/// page's. As with `ShareCard`, never a source's name or path, and no photo; and never the line of
/// stops left on the table, which is a note to oneself.
public struct LensCard: Sendable, Hashable {
    /// The page whose small charts the card draws, in its kind's arrangement.
    public let page: LensPage
    /// "204 photos · first used 2019 · last used 2025 · widest f/2": the photos of the range; the
    /// use and the maximum are the lens's own, as on the page.
    public let facts: String
    /// "Sample library · All time", or the range as the other cards name it.
    public let context: String

    /// `nil` with no photo to draw.
    ///
    /// - Parameters:
    ///   - track: the range's track.
    ///   - isPartial: a first scan is still filling the numbers in.
    public init?(page: LensPage, track: MonthHistogram, isSample: Bool, isPartial: Bool = false) {
        let item = page.item
        guard item.photos > 0 else { return nil }
        self.page = page
        facts = ["\(item.photos.formatted()) \(item.photosNoun)\(isPartial ? " so far" : "")",
                 item.firstUsed.map { "first used \($0.year)" }, item.lastUsed.map { "last used \($0.year)" },
                 item.widestText.map { $0.prefix(1).lowercased() + $0.dropFirst() }]
            .compactMap { $0 }.joined(separator: " · ")
        let time = page.range.flatMap { ShareCard.span(of: $0, in: track) }.map { ShareCard.timeText($0, months: true) } ?? "All time"
        context = (isSample ? ["Sample library"] : []).reduce(time) { "\($1) · \($0)" }
    }

    /// "Album Aster - XF23mmF2 R WR.png"; a name's slash or colon is no part of a path.
    public var fileName: String {
        "Album Aster - \(page.item.label.map { "/:".contains($0) ? "-" : String($0) }.joined()).png"
    }

    /// Every piece of text on the card but the numbers of its axes, for checking what it says.
    public var texts: [String] {
        page.nameParts + [facts, context] + page.charts.joined().flatMap { chart in
            [chart.title(page.item), chart.largest(page.item), chart.nothing(page.item)].compactMap { $0 } + chart.count(page.item).rows.map(\.label)
        }
    }
}
