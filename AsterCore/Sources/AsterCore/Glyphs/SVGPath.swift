import Foundation

public struct GlyphPoint: Sendable, Hashable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// One drawing step in absolute coordinates. Arcs and quadratic curves are
/// turned into cubic curves, so a renderer needs only these four.
public enum GlyphSegment: Sendable, Hashable {
    case move(GlyphPoint)
    case line(GlyphPoint)
    case cubic(GlyphPoint, GlyphPoint, GlyphPoint)
    case close

    public var points: [GlyphPoint] {
        switch self {
        case .move(let p), .line(let p): [p]
        case .cubic(let a, let b, let c): [a, b, c]
        case .close: []
        }
    }
}

/// A small parser for SVG path data: the M, L, H, V, C, S, Q, T, A and Z
/// commands in absolute and relative form, as used by the app's glyphs.
public enum SVGPath {
    public enum ParseError: Error, Equatable {
        case unexpectedCharacter(Character, offset: Int)
        case missingNumber(command: Character, offset: Int)
        case noCommand(offset: Int)
    }

    public static func parse(_ data: String) throws -> [GlyphSegment] {
        var scanner = Scanner(Array(data))
        var segments: [GlyphSegment] = []
        var current = GlyphPoint(x: 0, y: 0)
        var subpathStart = current
        var lastCubicControl: GlyphPoint?
        var lastQuadControl: GlyphPoint?
        var command: Character?

        while true {
            scanner.skipSeparators()
            guard let next = scanner.peek else { break }
            if next.isLetter {
                guard "MmLlHhVvCcSsQqTtAaZz".contains(next) else {
                    throw ParseError.unexpectedCharacter(next, offset: scanner.offset)
                }
                command = next
                scanner.advance()
            } else if command == nil || command == "Z" || command == "z" {
                throw ParseError.noCommand(offset: scanner.offset)
            }
            guard let cmd = command else { break }
            let relative = cmd.isLowercase
            func point(_ x: Double, _ y: Double) -> GlyphPoint {
                relative ? GlyphPoint(x: current.x + x, y: current.y + y) : GlyphPoint(x: x, y: y)
            }
            func numbers(_ count: Int) throws -> [Double] {
                try (0..<count).map { _ in
                    guard let value = scanner.number() else { throw ParseError.missingNumber(command: cmd, offset: scanner.offset) }
                    return value
                }
            }
            var cubicControl: GlyphPoint?
            var quadControl: GlyphPoint?

            switch cmd.uppercased().first! {
            case "M":
                let n = try numbers(2)
                current = point(n[0], n[1])
                subpathStart = current
                segments.append(.move(current))
                // Further pairs after a moveto are linetos.
                command = relative ? "l" : "L"
            case "L":
                let n = try numbers(2)
                current = point(n[0], n[1])
                segments.append(.line(current))
            case "H":
                let n = try numbers(1)
                current = GlyphPoint(x: relative ? current.x + n[0] : n[0], y: current.y)
                segments.append(.line(current))
            case "V":
                let n = try numbers(1)
                current = GlyphPoint(x: current.x, y: relative ? current.y + n[0] : n[0])
                segments.append(.line(current))
            case "C":
                let n = try numbers(6)
                let c1 = point(n[0], n[1]), c2 = point(n[2], n[3]), end = point(n[4], n[5])
                segments.append(.cubic(c1, c2, end))
                cubicControl = c2
                current = end
            case "S":
                let n = try numbers(4)
                let c1 = reflect(lastCubicControl, about: current)
                let c2 = point(n[0], n[1]), end = point(n[2], n[3])
                segments.append(.cubic(c1, c2, end))
                cubicControl = c2
                current = end
            case "Q":
                let n = try numbers(4)
                let control = point(n[0], n[1]), end = point(n[2], n[3])
                segments.append(quadratic(from: current, control: control, to: end))
                quadControl = control
                current = end
            case "T":
                let n = try numbers(2)
                let control = reflect(lastQuadControl, about: current), end = point(n[0], n[1])
                segments.append(quadratic(from: current, control: control, to: end))
                quadControl = control
                current = end
            case "A":
                let n = try numbers(3)
                guard let largeArc = scanner.flag(), let sweep = scanner.flag() else {
                    throw ParseError.missingNumber(command: cmd, offset: scanner.offset)
                }
                let e = try numbers(2)
                let end = point(e[0], e[1])
                segments += arc(from: current, to: end, rx: n[0], ry: n[1], rotation: n[2], largeArc: largeArc, sweep: sweep)
                current = end
            default: // Z
                segments.append(.close)
                current = subpathStart
            }
            lastCubicControl = cubicControl
            lastQuadControl = quadControl
        }
        return segments
    }

    private static func reflect(_ control: GlyphPoint?, about point: GlyphPoint) -> GlyphPoint {
        guard let control else { return point }
        return GlyphPoint(x: 2 * point.x - control.x, y: 2 * point.y - control.y)
    }

    private static func quadratic(from start: GlyphPoint, control: GlyphPoint, to end: GlyphPoint) -> GlyphSegment {
        let c1 = GlyphPoint(x: start.x + 2 / 3 * (control.x - start.x), y: start.y + 2 / 3 * (control.y - start.y))
        let c2 = GlyphPoint(x: end.x + 2 / 3 * (control.x - end.x), y: end.y + 2 / 3 * (control.y - end.y))
        return .cubic(c1, c2, end)
    }

    /// An elliptical arc as cubic curves of at most 90° each (SVG 1.1, appendix F.6).
    static func arc(
        from p1: GlyphPoint, to p2: GlyphPoint, rx: Double, ry: Double,
        rotation: Double, largeArc: Bool, sweep: Bool
    ) -> [GlyphSegment] {
        var rx = abs(rx), ry = abs(ry)
        if p1 == p2 { return [] }
        if rx == 0 || ry == 0 { return [.line(p2)] }
        let phi = rotation * .pi / 180, cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (p1.x - p2.x) / 2, dy = (p1.y - p2.y) / 2
        let x1p = cosPhi * dx + sinPhi * dy, y1p = -sinPhi * dx + cosPhi * dy
        // Scale radii up when they are too small to reach the end point.
        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1 { rx *= lambda.squareRoot(); ry *= lambda.squareRoot() }
        let numerator = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p
        let denominator = rx * rx * y1p * y1p + ry * ry * x1p * x1p
        var coefficient = (max(0, numerator) / denominator).squareRoot()
        if largeArc == sweep { coefficient = -coefficient }
        let cxp = coefficient * rx * y1p / ry, cyp = -coefficient * ry * x1p / rx
        let cx = cosPhi * cxp - sinPhi * cyp + (p1.x + p2.x) / 2
        let cy = sinPhi * cxp + cosPhi * cyp + (p1.y + p2.y) / 2

        func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            return a
        }
        let theta1 = angle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
        var delta = angle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
        if !sweep && delta > 0 { delta -= 2 * .pi }
        if sweep && delta < 0 { delta += 2 * .pi }

        let count = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / Double(count)
        let k = 4 / 3 * tan(step / 4)
        func onEllipse(_ t: Double) -> GlyphPoint {
            GlyphPoint(x: cx + rx * cos(t) * cosPhi - ry * sin(t) * sinPhi, y: cy + rx * cos(t) * sinPhi + ry * sin(t) * cosPhi)
        }
        func derivative(_ t: Double) -> (Double, Double) {
            (-rx * sin(t) * cosPhi - ry * cos(t) * sinPhi, -rx * sin(t) * sinPhi + ry * cos(t) * cosPhi)
        }
        var segments: [GlyphSegment] = []
        var t = theta1
        for index in 0..<count {
            let t2 = t + step
            let a = onEllipse(t), b = index == count - 1 ? p2 : onEllipse(t2)
            let da = derivative(t), db = derivative(t2)
            segments.append(.cubic(
                GlyphPoint(x: a.x + k * da.0, y: a.y + k * da.1),
                GlyphPoint(x: b.x - k * db.0, y: b.y - k * db.1),
                b
            ))
            t = t2
        }
        return segments
    }

    /// Reads numbers and flags from path data.
    private struct Scanner {
        let characters: [Character]
        var offset = 0

        init(_ characters: [Character]) { self.characters = characters }

        var peek: Character? { offset < characters.count ? characters[offset] : nil }
        mutating func advance() { offset += 1 }

        mutating func skipSeparators() {
            while let c = peek, c.isWhitespace || c == "," { advance() }
        }

        /// A number such as `12`, `-3.5`, `.4` or `1e-2`. A second decimal
        /// point starts the next number, so `.6.4` reads as 0.6 then 0.4.
        mutating func number() -> Double? {
            skipSeparators()
            let start = offset
            if let c = peek, c == "-" || c == "+" { advance() }
            var digits = false, dot = false
            while let c = peek {
                if c.isASCII && c.isNumber { digits = true; advance() }
                else if c == "." && !dot { dot = true; advance() }
                else { break }
            }
            if digits, let c = peek, c == "e" || c == "E" {
                let save = offset
                advance()
                if let s = peek, s == "-" || s == "+" { advance() }
                var exponent = false
                while let c = peek, c.isASCII && c.isNumber { exponent = true; advance() }
                if !exponent { offset = save }
            }
            guard digits else { offset = start; return nil }
            return Double(String(characters[start..<offset]))
        }

        /// An arc flag: a single 0 or 1, which may be packed against the next number.
        mutating func flag() -> Bool? {
            skipSeparators()
            guard let c = peek, c == "0" || c == "1" else { return nil }
            advance()
            return c == "1"
        }
    }
}
