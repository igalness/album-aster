import Foundation

// M36-04: what the lens page says, for the screen, VoiceOver and the card (M37). Sentence case:
// the screen sets its labels in capitals.

extension LensPage {
    /// The small charts its kind of lens has, row by row; a chart alone in its row is as wide as
    /// two. A prime has no Focal lengths; a phone's lens has neither that nor Apertures.
    public var charts: [[PageChart]] {
        switch kind {
        case .zoom: [[.timeline, .companions], [.focalLengths, .apertures]]
        case .prime: [[.timeline, .companions], [.apertures]]
        case .phone: [[.timeline], [.companions]]
        }
    }

    /// A line under the photos.
    public struct Line: Sendable, Hashable, Identifiable {
        public let id: String
        public let text: String

        public init(id: String, text: String) {
            self.id = id
            self.text = text
        }
    }

    /// The lines under the photos, as drawn and as read.
    public var lines: [Line] {
        [("used", item.usedLine), ("focal", item.focalLine), ("widest", item.widestLine), ("mostly", item.mostlyLine), ("stopsLeft", item.stopsLeftLine),
         ("phone", kind == .phone ? "A phone lens: its aperture and focal length are fixed." : nil)]
            .compactMap { id, text in text.map { Line(id: id, text: $0) } }
    }

    /// The name in the parts it may break between: a phone's lens at its dot, which is then not
    /// drawn ("iPhone 13" over "ultra wide"); every other name is one part, broken between words.
    public var nameParts: [String] {
        CleanUp.phoneLensParts(item.label).map { [$0.device, $0.camera] } ?? [item.label]
    }
}

extension SummaryRow {
    /// A row of the list for VoiceOver: "XF23mmF2 R WR, 204 photos, 15 percent".
    public var spokenRow: String {
        let percent = Int((share * 100).rounded())
        return "\(label), \(value.formatted()) \(value == 1 ? "photo" : "photos"), \(percent == 0 && value > 0 ? "less than 1" : String(percent)) percent"
    }
}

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

    /// "23 mm · 35 mm in full-frame terms"; "23 mm" where the equivalent is not known.
    public var focalLine: String? {
        guard let focal else { return nil }
        func text(_ length: Double) -> String { "\(CleanUp.focalLengthKey(length)) mm" }
        return text(focal.length) + (focal.equivalent.map { " · \(text($0)) in full-frame terms" } ?? "")
    }

    /// "Widest f/1.4 · from the file"; "Widest f/2.8 – f/4 · from its name".
    public var widestLine: String? { widestText.map { "\($0) · \(widest?.origin.words ?? "")" } }

    /// "Widest f/2.8 – f/4".
    var widestText: String? {
        guard let widest else { return nil }
        func text(_ value: Double) -> String {
            let tenth = (value * 10).rounded() / 10
            return "f/" + (tenth == tenth.rounded() ? String(Int(tenth)) : String(format: "%.1f", tenth))
        }
        return "Widest " + (widest.varies ? "\(text(widest.widest)) – \(text(widest.narrowest))" : text(widest.widest))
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
        if self == .companions { return "\(title(item)): \(count.values), \(most), \(photos)" }
        let shown = count.rows.filter { $0.value > 0 }
        func name(_ row: SummaryRow) -> String { Month(key: row.key).map(\.spokenLabel) ?? row.label }
        guard let first = shown.first, let last = shown.last, shown.count > 1 else { return "\(title(item)): \(name(row)), \(photos)" }
        return "\(title(item)): \(name(first)) to \(name(last)), \(most), \(photos)"
    }
}
