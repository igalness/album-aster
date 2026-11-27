import CoreGraphics
import Foundation
import GRDB
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AsterCore

/// An invented picture: a plain colour field with a diagonal, as PNG or JPEG.
func inventedImage(width: Int, height: Int, type: UTType = .png, red: CGFloat = 0.9) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(red: red, green: 0.4, blue: 0.2, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    context.setLineWidth(4)
    context.strokeLineSegments(between: [.zero, CGPoint(x: width, y: height)])
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}

private func pixelSize(_ data: Data) -> (Int, Int)? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int
    else { return nil }
    return (width, height)
}

/// M15-03: the saved set of tile photos, one folder per source.
@Suite struct TilePhotoFilesTests {
    @Test func savedInOrderAndReplacedWhole() throws {
        let temp = try TemporaryDirectory()
        let files = TilePhotoFiles(root: temp.url.appending(path: "Tile Photos"))
        #expect(files.saved(for: 1).isEmpty)
        try files.replace([Data("a".utf8), Data("b".utf8), Data("c".utf8)], for: 1)
        #expect(try files.saved(for: 1).map { String(decoding: try Data(contentsOf: $0), as: UTF8.self) } == ["a", "b", "c"])
        try files.replace([Data("d".utf8), Data("e".utf8)], for: 1)
        #expect(try files.saved(for: 1).map { String(decoding: try Data(contentsOf: $0), as: UTF8.self) } == ["d", "e"])
        // Nothing half-written is left beside the set.
        #expect(try FileManager.default.contentsOfDirectory(atPath: files.root.path).sorted() == ["1"])
    }

    @Test func removingOneSourceLeavesTheOthers() throws {
        let temp = try TemporaryDirectory()
        let files = TilePhotoFiles(root: temp.url.appending(path: "Tile Photos"))
        try files.replace([Data("a".utf8), Data("b".utf8)], for: 1)
        try files.replace([Data("c".utf8), Data("d".utf8)], for: 2)
        files.remove(1)
        #expect(files.saved(for: 1).isEmpty)
        #expect(files.saved(for: 2).count == 2)
        #expect(!files.isEmpty)
    }

    @Test func removeAllLeavesNothingOnDisk() throws {
        let temp = try TemporaryDirectory()
        let files = TilePhotoFiles(root: temp.url.appending(path: "Tile Photos"))
        try files.replace([Data("a".utf8), Data("b".utf8)], for: 1)
        try files.replace([Data("c".utf8), Data("d".utf8)], for: 7)
        files.removeAll()
        #expect(files.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: files.root.path))
    }

    @Test func pruneKeepsOnlySourcesInTheStore() throws {
        let temp = try TemporaryDirectory()
        let files = TilePhotoFiles(root: temp.url.appending(path: "Tile Photos"))
        for id: Int64 in [1, 2, 3] { try files.replace([Data("x".utf8), Data("y".utf8)], for: id) }
        files.prune(keeping: [2])
        #expect(files.saved(for: 1).isEmpty)
        #expect(files.saved(for: 2).count == 2)
        #expect(files.saved(for: 3).isEmpty)
    }

    @Test func sourcesWithASavedSet() throws {
        let temp = try TemporaryDirectory()
        let files = TilePhotoFiles(root: temp.url.appending(path: "Tile Photos"))
        try files.replace([Data("x".utf8), Data("y".utf8)], for: 4)
        try files.replace([Data("x".utf8), Data("y".utf8)], for: 9)
        #expect(files.sourceIds == [4, 9])
    }
}

/// M15-03: thumbnails made with ImageIO.
@Suite struct TileThumbnailTests {
    @Test func aSmallJPEGWithTheLongEdgeAsked() throws {
        let temp = try TemporaryDirectory()
        let wide = temp.url.appending(path: "wide.png")
        try inventedImage(width: 2000, height: 1000).write(to: wide)
        let jpeg = try #require(TileThumbnail.jpeg(contentsOf: wide))
        #expect(jpeg.starts(with: [0xFF, 0xD8]))
        let size = try #require(pixelSize(jpeg))
        #expect(size.0 == TileThumbnail.longEdge)
        #expect(size.1 == TileThumbnail.longEdge / 2)
    }

    @Test func neverLargerThanTheOriginal() throws {
        let temp = try TemporaryDirectory()
        let small = temp.url.appending(path: "small.jpg")
        try inventedImage(width: 320, height: 240, type: .jpeg).write(to: small)
        let size = try #require(TileThumbnail.jpeg(contentsOf: small).flatMap(pixelSize))
        #expect(size.0 == 320 && size.1 == 240)
    }

    @Test func notAPictureGivesNothing() throws {
        let temp = try TemporaryDirectory()
        let text = temp.url.appending(path: "note.jpg")
        try Data("not a picture".utf8).write(to: text)
        #expect(TileThumbnail.jpeg(contentsOf: text) == nil)
        #expect(TileThumbnail.jpeg(contentsOf: temp.url.appending(path: "missing.jpg")) == nil)
    }
}

/// M15-03: if a chosen photo cannot be read, try another from the same group, then leave the slot out.
@Suite struct TilePhotoPickerTests {
    private func photo(_ id: String) -> TilePhotoCandidate {
        TilePhotoCandidate(sourceItemId: id, captureDate: "2020-01-01T00:00:00", isMarked: false)
    }

    @Test func triesTheNextCandidateInTheGroup() {
        var asked: [String] = []
        let read = TilePhotoPicker.read([[photo("a1"), photo("a2")], [photo("b1")], [photo("c1"), photo("c2"), photo("c3")]]) {
            asked.append($0.sourceItemId)
            return ["a1", "c1", "c2"].contains($0.sourceItemId) ? nil : Data($0.sourceItemId.utf8)
        }
        #expect(read.map { String(decoding: $0, as: UTF8.self) } == ["a2", "b1", "c3"])
        #expect(asked == ["a1", "a2", "b1", "c1", "c2", "c3"])
    }

    @Test func aGroupWithNothingReadableIsLeftOut() {
        let read = TilePhotoPicker.read([[photo("a")], [photo("b1"), photo("b2")], [photo("c")]]) {
            $0.sourceItemId.hasPrefix("b") ? nil : Data($0.sourceItemId.utf8)
        }
        #expect(read.map { String(decoding: $0, as: UTF8.self) } == ["a", "c"])
    }

    @Test func stopsWhenAsked() {
        var asked = 0
        let read = TilePhotoPicker.read([[photo("a")], [photo("b")], [photo("c")]], shouldStop: { asked >= 1 }) {
            asked += 1
            return Data($0.sourceItemId.utf8)
        }
        #expect(read.count == 1)
    }
}

/// M15-01, M15-03: a Lightroom photo's preview, through previews.db.
@Suite struct LightroomPreviewsTests {
    /// The fixture library copied, with an invented previews.db and previews for a01 and a02 (and a03's file missing).
    private func libraryWithPreviews(_ temp: TemporaryDirectory) throws -> URL {
        let library = temp.url.appending(path: "Fixture.lrlibrary")
        try FileManager.default.copyItem(at: Fixture.library, to: library)
        let account = library.appending(path: "0123456789abcdef0123456789abcdef")
        let previews = account.appending(path: "previews/ab", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: previews, withIntermediateDirectories: true)
        try inventedImage(width: 320, height: 213, type: .jpeg).write(to: previews.appending(path: "a01small"))
        try inventedImage(width: 2048, height: 1365, type: .jpeg, red: 0.2).write(to: previews.appending(path: "a01large"))
        try inventedImage(width: 240, height: 320, type: .jpeg).write(to: previews.appending(path: "a02small"))
        let queue = try DatabaseQueue(path: account.appending(path: "previews.db").path)
        // Paths as Lightroom writes them: absolute, from wherever the library was then.
        let old = "/Users/someone/Pictures/Lightroom Library.lrlibrary/0123456789abcdef0123456789abcdef/previews/ab/"
        try queue.write { db in
            try db.execute(sql: """
                CREATE TABLE RenditionPath( localAssetId NOT NULL, longSide NOT NULL, path NOT NULL );
                CREATE UNIQUE INDEX RenditionPath_primaryKey ON RenditionPath( localAssetId, longSide );
                CREATE TABLE schemaVersion( currentVersion, backwardCompatibleToVersion );
                INSERT INTO schemaVersion VALUES ('1.04', '1.04');
                """)
            for (id, side, name) in [(1.0, 320.0, "a01small"), (1.0, 2048.0, "a01large"), (2.0, 320.0, "a02small"), (3.0, 320.0, "a03gone")] {
                try db.execute(sql: "INSERT INTO RenditionPath VALUES (?, ?, ?)", arguments: [id, side, old + name])
            }
        }
        try queue.close()
        return library
    }

    @Test func matchesCatalogItemsToTheirPreviews() throws {
        let temp = try TemporaryDirectory()
        let library = try libraryWithPreviews(temp)
        let previews = try LightroomPreviews(library: library)
        let urls = previews.previewURLs(for: ["a01", "a02", "a03", "a04", "nope"])
        // The smallest of at least 480 on the long side, else the largest; inside this library, wherever it was.
        #expect(urls["a01"]?.lastPathComponent == "a01large")
        #expect(urls["a02"]?.lastPathComponent == "a02small")
        #expect(urls["a01"]?.resolvingSymlinksInPath().path.hasPrefix(library.resolvingSymlinksInPath().path) == true)
        #expect(urls["a03"] == nil) // its file is missing
        #expect(urls["a04"] == nil) // no preview
        #expect(urls["nope"] == nil) // not in the catalog
        #expect(TileThumbnail.jpeg(contentsOf: try #require(urls["a02"])) != nil)
    }

    @Test func aLibraryWithoutPreviewsGivesNone() throws {
        let previews = try LightroomPreviews(library: Fixture.library)
        #expect(previews.previewURLs(for: ["a01"]).isEmpty)
    }

    @Test func neverWritesToTheLibrary() throws {
        let temp = try TemporaryDirectory()
        let library = try libraryWithPreviews(temp)
        func listing() throws -> [String: Date] {
            let paths = FileManager.default.subpaths(atPath: library.path) ?? []
            return Dictionary(uniqueKeysWithValues: try paths.map { path in
                (path, try FileManager.default.attributesOfItem(atPath: library.appending(path: path).path)[.modificationDate] as! Date)
            })
        }
        let before = try listing()
        _ = try LightroomPreviews(library: library).previewURLs(for: ["a01", "a02"])
        #expect(try listing() == before)
    }
}
