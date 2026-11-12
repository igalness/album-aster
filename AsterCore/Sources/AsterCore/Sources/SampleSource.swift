/// A made-up library of ten photos. It proves a new source needs nothing
/// outside its own file, and gives SwiftUI previews data without a real library.
public struct SampleSource: LibrarySource {
    public static let kind = "sample"

    public init() {}

    public var displayName: String { "Sample library" }
    public var location: String { "sample" }

    public func scan(_ emit: (MediaItem) throws -> Void) throws -> Int {
        let shots: [(make: String, model: String, lens: String, focal: Double, focal35: Double, f: Double, date: String, country: (code: String, name: String)?)] = [
            ("FUJIFILM", "X-T5", "XF23mmF1.4 R LM WR", 23, 35, 1.4, "2024-05-01T09:00:00", ("PT", "Portugal")),
            ("FUJIFILM", "X-T5", "XF23mmF1.4 R LM WR", 23, 35, 2.8, "2024-05-01T09:05:00", ("PT", "Portugal")),
            ("FUJIFILM", "X-T5", "XF33mmF1.4 R LM WR", 33, 50, 2.0, "2024-05-02T18:30:00", ("PT", "Portugal")),
            ("NIKON CORPORATION", "NIKON D610", "85.0 mm f/1.8", 85, 85, 1.8, "2016-08-20T17:00:00", ("GR", "Greece")),
            ("NIKON CORPORATION", "NIKON D610", "50.0 mm f/1.4", 50, 50, 2.8, "2016-08-21T11:00:00", ("GR", "Greece")),
            ("NIKON CORPORATION", "NIKON D610", "50.0 mm f/1.4", 50, 50, 4.0, "2017-01-03T12:00:00", nil),
            ("Apple", "iPhone 16", "iPhone 16 back dual wide camera 6.765mm f/1.78", 6.765, 26, 1.78, "2025-02-14T20:00:00", ("IL", "Israel")),
            ("Apple", "iPhone 16", "iPhone 16 front camera 2.69mm f/1.9", 2.69, 23, 1.9, "2025-02-14T20:01:00", ("IL", "Israel")),
            ("Apple", "iPhone 16", "iPhone 16 back dual wide camera 1.56mm f/2.2", 1.56, 13, 2.2, "2025-06-01T08:00:00", nil),
            ("Panasonic", "DMC-FZ35", "", 4.8, 27, 3.3, "2010-07-10T15:00:00", ("BG", "Bulgaria")),
        ]
        for (index, shot) in shots.enumerated() {
            var item = MediaItem(sourceItemId: "sample-\(index + 1)", kind: .photo)
            item.makeRaw = shot.make
            item.modelRaw = shot.model
            item.lens = shot.lens.isEmpty ? nil : shot.lens
            item.focalLength = shot.focal
            item.focalLength35 = shot.focal35
            item.aperture = shot.f
            item.captureDate = shot.date
            item.countryCode = shot.country?.code
            item.countryName = shot.country?.name
            item.fileName = "SAMPLE_\(index + 1).JPG"
            item.fileFormat = "JPG"
            try emit(item)
        }
        return shots.count
    }
}
