import Foundation
import Testing
@testable import AsterCore

@Suite struct SVGPathTests {
    private func p(_ x: Double, _ y: Double) -> GlyphPoint { GlyphPoint(x: x, y: y) }

    @Test func absoluteAndRelativeLines() throws {
        let segments = try SVGPath.parse("M3 8h4l1.5-3H17V5L20 6z")
        #expect(segments == [
            .move(p(3, 8)), .line(p(7, 8)), .line(p(8.5, 5)), .line(p(17, 5)), .line(p(17, 5)),
            .line(p(20, 6)), .close,
        ])
    }

    @Test func implicitCommandsRepeat() throws {
        // Pairs after a moveto are linetos; a relative moveto makes them relative.
        #expect(try SVGPath.parse("m1 1 2 0 0 2") == [.move(p(1, 1)), .line(p(3, 1)), .line(p(3, 3))])
        #expect(try SVGPath.parse("M1 1L2 2 3 3") == [.move(p(1, 1)), .line(p(2, 2)), .line(p(3, 3))])
    }

    @Test func packedNumbers() throws {
        // "-.6.4" is two numbers, -0.6 and 0.4; ".4" alone is 0.4.
        let segments = try SVGPath.parse("M10 10l-.6.4h.4")
        #expect(segments == [.move(p(10, 10)), .line(p(9.4, 10.4)), .line(p(9.8, 10.4))])
    }

    @Test func cubicCurvesAndSmoothCurves() throws {
        let segments = try SVGPath.parse("M0 0c1 2 3 4 5 6s7 8 9 10")
        #expect(segments == [
            .move(p(0, 0)),
            .cubic(p(1, 2), p(3, 4), p(5, 6)),
            // The first control point mirrors the previous second one.
            .cubic(p(7, 8), p(12, 14), p(14, 16)),
        ])
    }

    @Test func closeReturnsToTheSubpathStart() throws {
        let segments = try SVGPath.parse("M2 2h4v4zm1 1h1")
        #expect(segments.suffix(2) == [.move(p(3, 3)), .line(p(4, 3))])
    }

    @Test func arcsBecomeCubicsEndingOnTheArc() throws {
        // A full circle of radius 3.5 centred on (12, 13.5), drawn as two half arcs.
        let segments = try SVGPath.parse("M8.5 13.5a3.5 3.5 0 1 0 7 0a3.5 3.5 0 1 0-7 0")
        let cubics = segments.compactMap { segment -> (GlyphPoint, GlyphPoint, GlyphPoint)? in
            if case let .cubic(a, b, c) = segment { return (a, b, c) }
            return nil
        }
        #expect(cubics.count >= 4)
        for (_, _, end) in cubics {
            let distance = ((end.x - 12) * (end.x - 12) + (end.y - 13.5) * (end.y - 13.5)).squareRoot()
            #expect(abs(distance - 3.5) < 0.001)
        }
        let last = try #require(cubics.last?.2)
        #expect(abs(last.x - 8.5) < 0.001 && abs(last.y - 13.5) < 0.001)
    }

    @Test func malformedPathsThrow() {
        #expect(throws: SVGPath.ParseError.self) { try SVGPath.parse("M3") }
        #expect(throws: SVGPath.ParseError.self) { try SVGPath.parse("3 4") }
        #expect(throws: SVGPath.ParseError.self) { try SVGPath.parse("M3 4X5") }
    }
}

@Suite struct GlyphCatalogTests {
    @Test func everyGlyphParsesInsideItsViewBox() throws {
        for glyph in Glyph.allCases {
            let segments = try SVGPath.parse(glyph.pathData)
            #expect(!segments.isEmpty, "\(glyph)")
            let box = glyph.viewBox
            for point in segments.flatMap(\.points) {
                #expect(point.x >= -0.5 && point.x <= box + 0.5 && point.y >= -0.5 && point.y <= box + 0.5, "\(glyph) \(point)")
            }
        }
    }

    @Test func everyDeviceClassHasAGlyph() {
        for deviceClass in DeviceClass.allCases {
            #expect(Glyph.allCases.contains(Glyph.forDevice(deviceClass)))
        }
        #expect(Glyph.forDevice(.dslr) == .dslr)
        #expect(Glyph.forDevice(.phoneClassic) == .phoneClassic)
    }

    @Test func iPhonesAndIPadsUseSystemSymbols() {
        #expect(Glyph.systemSymbol(for: .phoneModern, brand: "Apple") == "iphone")
        #expect(Glyph.systemSymbol(for: .phoneHomeButton, brand: "Apple") == "iphone.homebutton")
        #expect(Glyph.systemSymbol(for: .tablet, brand: "Apple") == "ipad")
        #expect(Glyph.systemSymbol(for: .phoneModern, brand: "Xiaomi") == nil)
        #expect(Glyph.systemSymbol(for: .dslr, brand: "Nikon") == nil)
    }

    @Test func lensGlyphsFollowTheLensName() {
        #expect(Glyph.forLens("iPhone 13 back dual wide camera 5.1mm f/1.6", isPhone: true) == .phoneLens)
        #expect(Glyph.forLens("50.0 mm f/1.4", isPhone: false) == .prime)
        #expect(Glyph.forLens("TAMRON SP 24-70mm F/2.8 Di VC USD G2 A032N", isPhone: false) == .zoom)
        #expect(Glyph.forLens("70-200mm f/2.8", isPhone: false) == .telephoto)
        #expect(Glyph.forLens("XF16mmF2.8 R WR", isPhone: false) == .wide)
        #expect(Glyph.forLens("XF23mmF1.4 R LM WR", isPhone: false) == .prime)
        #expect(Glyph.forLens("150-600mm", isPhone: false) == .telephoto)
    }
}
