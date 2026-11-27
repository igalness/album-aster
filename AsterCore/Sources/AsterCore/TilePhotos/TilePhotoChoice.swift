import Foundation
import GRDB

/// A photo that may go on its source's tile (M15-02): already free of videos,
/// screenshots and rejected photos.
public struct TilePhotoCandidate: Sendable, Hashable {
    public let sourceItemId: String
    /// As stored; a date with no usable year counts as undated.
    public let captureDate: String?
    /// Rated 4 or 5 (Apple Photos favourites are stored as 5), or flagged as a pick.
    public let isMarked: Bool
    /// A folder's JPEG beside a RAW file, relative to the folder: a second file to try.
    public let twin: String?

    public init(sourceItemId: String, captureDate: String?, isMarked: Bool, twin: String? = nil) {
        self.sourceItemId = sourceItemId
        self.captureDate = captureDate
        self.isMarked = isMarked
        self.twin = twin
    }

    var isDated: Bool { MediaStore.captureMonth(captureDate) != nil }
}

/// Which photos a tile shows (spec 1.1.0, "Which photos").
public enum TilePhotoChoice {
    /// Photos to try per group before that slot is left out.
    public static let candidatesPerGroup = 5

    /// The dated photos split into three groups of equal size by date (early,
    /// middle, late), each group's candidates in the order to try them: marked
    /// photos first, then the rest, each part in random order.
    ///
    /// - With fewer than two dated photos, every candidate is used instead,
    ///   in random order ("a source with no dated photos picks from all").
    /// - Fewer than two candidates in all: no stack, so no groups.
    /// - Fewer than three photos make as many groups as there are photos.
    public static func choose(from candidates: [TilePhotoCandidate], perGroup: Int = candidatesPerGroup,
                              using random: inout some RandomNumberGenerator) -> [[TilePhotoCandidate]] {
        guard candidates.count >= 2 else { return [] }
        let dated = candidates.filter(\.isDated)
        let pool: [TilePhotoCandidate]
        if dated.count >= 2 {
            // By date and time; the item ID breaks ties so the split never depends on the store's order.
            pool = dated.sorted { ($0.captureDate ?? "", $0.sourceItemId) < ($1.captureDate ?? "", $1.sourceItemId) }
        } else {
            pool = candidates.sorted { $0.sourceItemId < $1.sourceItemId }.shuffled(using: &random)
        }
        let groupCount = min(3, pool.count)
        return (0..<groupCount).map { index in
            let group = pool[(index * pool.count / groupCount)..<((index + 1) * pool.count / groupCount)]
            let marked = group.filter(\.isMarked).shuffled(using: &random)
            let rest = group.filter { !$0.isMarked }.shuffled(using: &random)
            return Array((marked + rest).prefix(perGroup))
        }
    }

    /// `choose` with the system's random numbers.
    public static func choose(from candidates: [TilePhotoCandidate], perGroup: Int = candidatesPerGroup) -> [[TilePhotoCandidate]] {
        var random = SystemRandomNumberGenerator()
        return choose(from: candidates, perGroup: perGroup, using: &random)
    }
}

extension MediaStore {
    /// Every photo of a source that may go on its tile: photos only (never a
    /// video or an Apple Photos screenshot), never one flagged as rejected, and
    /// never a file that looks like a screenshot: named "Screenshot…" or
    /// "Screen Shot…", or a PNG with no camera. Hidden Apple Photos are never in
    /// the store; one hidden after the scan is refused when its thumbnail is asked for.
    public func tilePhotoCandidates(inSource sourceId: Int64) throws -> [TilePhotoCandidate] {
        try writer.read { db in
            let rows = try Row.fetchCursor(db, sql: """
                SELECT m.source_item_id, m.capture_date,
                       COALESCE(m.rating, 0) >= 4 OR COALESCE(m.pick_flag, '') = 'pick',
                       (SELECT a.value FROM item_attribute a WHERE a.item_id = m.id AND a.key = 'folder.twin')
                FROM media_item m
                WHERE m.source_id = ? AND m.media_kind = 'photo'
                  AND COALESCE(m.pick_flag, '') != 'reject'
                  AND NOT (lower(COALESCE(m.file_name, '')) LIKE 'screenshot%'
                           OR lower(COALESCE(m.file_name, '')) LIKE 'screen shot%')
                  AND NOT (upper(COALESCE(m.file_format, '')) = 'PNG' AND COALESCE(trim(m.make_raw), '') = '')
                """, arguments: [sourceId])
            var candidates: [TilePhotoCandidate] = []
            while let row = try rows.next() {
                candidates.append(TilePhotoCandidate(sourceItemId: row[0], captureDate: row[1], isMarked: row[2], twin: row[3]))
            }
            return candidates
        }
    }
}
