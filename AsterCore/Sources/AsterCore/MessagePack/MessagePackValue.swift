/// A decoded MessagePack value.
///
/// Map keys are always strings: Lightroom documents only use string keys, and
/// any other key type is converted to a string when decoding. Binary and
/// extension values are not needed by any importer, so the decoder skips their
/// bytes and leaves `.skipped` in their place.
public enum MessagePackValue: Hashable, Sendable {
    case `nil`
    case bool(Bool)
    /// Every integer that fits in `Int64`, signed or unsigned on the wire.
    case int(Int64)
    /// Unsigned 64-bit integers above `Int64.max`.
    case uint(UInt64)
    /// Both float 32 and float 64.
    case double(Double)
    case string(String)
    case array([MessagePackValue])
    case map([String: MessagePackValue])
    /// A bin or ext value whose bytes were skipped.
    case skipped
}

extension MessagePackValue {
    /// The value for `key` when this is a map, otherwise `.nil`.
    /// Chains safely: `doc["xmp"]["tiff"]["Make"]`.
    public subscript(key: String) -> MessagePackValue {
        if case .map(let map) = self { return map[key] ?? .nil }
        return .nil
    }

    /// The element at `index` when this is an array and the index is in range, otherwise `.nil`.
    public subscript(index: Int) -> MessagePackValue {
        if case .array(let array) = self, array.indices.contains(index) { return array[index] }
        return .nil
    }

    public var isNil: Bool {
        if case .nil = self { return true }
        return false
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    /// The value as an integer, for integer cases that fit in `Int64`.
    public var intValue: Int64? {
        if case .int(let i) = self { return i }
        return nil
    }

    /// Any numeric value as a `Double`.
    public var doubleValue: Double? {
        switch self {
        case .int(let i): Double(i)
        case .uint(let u): Double(u)
        case .double(let d): d
        default: nil
        }
    }

    /// A Lightroom rational: a two-element `[numerator, denominator]` array,
    /// divided. Plain numbers are returned as they are. `nil` when the
    /// denominator is zero or the shape is wrong.
    public var rationalValue: Double? {
        if case .array(let parts) = self {
            guard parts.count == 2,
                  let numerator = parts[0].doubleValue,
                  let denominator = parts[1].doubleValue,
                  denominator != 0
            else { return nil }
            return numerator / denominator
        }
        return doubleValue
    }

    public var arrayValue: [MessagePackValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    public var mapValue: [String: MessagePackValue]? {
        if case .map(let m) = self { return m }
        return nil
    }
}
