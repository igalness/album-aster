import Foundation

// M36-04: what the lens page says, for the screen, VoiceOver and (M37) the card. Sentence case:
// the screen sets its labels in capitals.

extension ItemPage {
    public var photosNoun: String { photos == 1 ? "photo" : "photos" }

    /// "15.3% of photos with a known lens": the share its row in the list gives.
    public var shareLine: String {
        "\(share.formatted(.percent.precision(.fractionLength(1)))) of photos with a known lens"
    }

    /// "First used 2019 · last used 2025", by month while the page is; `nil` with no dated photo.
    public var usedLine: String? {
        guard let firstUsed, let lastUsed else { return nil }
        func text(_ month: Month) -> String { byMonth ? Self.capitalised(month) : String(month.year) }
        return "First used \(text(firstUsed)) · last used \(text(lastUsed))"
    }

    /// "Widest f/1.4 · from the file"; "Widest f/2.8 – f/4 · from its name".
    public var widestLine: String? {
        guard let widest else { return nil }
        func text(_ value: Double) -> String {
            let tenth = (value * 10).rounded() / 10
            return "f/" + (tenth == tenth.rounded() ? String(Int(tenth)) : String(format: "%.1f", tenth))
        }
        let ends = widest.varies ? "\(text(widest.widest)) – \(text(widest.narrowest))" : text(widest.widest)
        return "Widest \(ends) · \(widest.origin.words)"
    }

    /// "Mostly on X-T3 · 62%".
    public var mostlyLine: String? {
        mostlyWith.map { "Mostly on \($0.label) · \($0.share.formatted(.percent.precision(.fractionLength(0))))" }
    }

    /// Stops down's line, for this lens.
    public var stopsLeftLine: String? {
        guard photos > 0, let stopsLeft else { return nil }
        return "Stops left on the table · \(stopsLeft.formatted()) \(stopsLeft == 1 ? "photo" : "photos") at ISO 3,200 or above, two or more stops down"
    }

    /// "Mar 2019".
    static func capitalised(_ month: Month) -> String {
        let label = month.longLabel
        return label.prefix(1).uppercased() + label.dropFirst().lowercased()
    }
}

/// A page's four small charts, in reading order.
public enum PageChart: String, Sendable, Hashable, CaseIterable, Identifiable {
    case timeline, companions, focalLengths, apertures

    public var id: String { rawValue }

    public func count(_ item: ItemPage) -> PageCount {
        switch self {
        case .timeline: item.timeline
        case .companions: item.companions
        case .focalLengths: item.focalLengths
        case .apertures: item.apertures
        }
    }

    public func title(_ item: ItemPage) -> String {
        switch self {
        case .timeline: item.byMonth ? "Months" : "Years"
        case .companions: "Cameras"
        case .focalLengths: "Focal lengths"
        case .apertures: "Apertures"
        }
    }

    /// "Most in 2022", "Mostly 23 mm"; `nil` with nothing to show.
    public func largest(_ item: ItemPage) -> String? {
        guard let row = count(item).largest else { return nil }
        guard self == .timeline else { return "Mostly \(row.label)" }
        if row.key == SummaryRow.earlierKey { return "Most earlier" }
        return "Most in \(Month(key: row.key).map(ItemPage.capitalised) ?? row.label)"
    }

    /// Why there is nothing to draw, in one line; `nil` when there is something.
    public func nothing(_ item: ItemPage) -> String? {
        guard count(item).largest == nil else { return nil }
        return switch self {
        case .timeline: "None of these photos has a date."
        case .companions: "None of these photos names a camera."
        case .focalLengths: "None of these photos has a focal length."
        case .apertures: "None of these photos records an aperture."
        }
    }

    /// One summary for VoiceOver: "Years: 2020 to 2025, most in 2021, 61 photos".
    public func spoken(_ item: ItemPage) -> String {
        let count = count(item)
        guard let row = count.largest, let largest = largest(item) else { return "\(title(item)): \(nothing(item) ?? "")" }
        let photos = "\(row.value.formatted()) \(row.value == 1 ? "photo" : "photos")"
        let most = largest.prefix(1).lowercased() + largest.dropFirst()
        if self == .companions { return "\(title(item)): \(count.rows.count), \(most), \(photos)" }
        let shown = count.rows.filter { $0.value > 0 }
        func name(_ row: SummaryRow) -> String { Month(key: row.key).map(\.spokenLabel) ?? row.label }
        guard let first = shown.first, let last = shown.last, shown.count > 1 else { return "\(title(item)): \(name(row)), \(photos)" }
        return "\(title(item)): \(name(first)) to \(name(last)), \(most), \(photos)"
    }
}
