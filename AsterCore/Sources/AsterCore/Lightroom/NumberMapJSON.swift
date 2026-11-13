import Foundation

/// Writes a flat name-to-number map as compact JSON with keys in code-point
/// order and numbers in their shortest round-trip form. About ten times
/// faster than `JSONSerialization`; a Lightroom scan writes two such maps per photo.
enum NumberMapJSON {
    static func string(_ map: [String: Double]) -> String {
        let keys = map.keys.sorted()
        var out = "{"
        for (index, key) in keys.enumerated() {
            if index > 0 { out += "," }
            appendQuoted(key, to: &out)
            out += ":"
            out += number(map[key]!)
        }
        out += "}"
        return out
    }

    /// Integral values as integers, others in Swift's shortest round-trip form.
    static func number(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int(value)) }
        return "\(value)"
    }

    private static func appendQuoted(_ s: String, to out: inout String) {
        out += "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "/": out += "\\/"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case _ where scalar.value < 0x20: out += String(format: "\\u%04x", scalar.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        out += "\""
    }
}
