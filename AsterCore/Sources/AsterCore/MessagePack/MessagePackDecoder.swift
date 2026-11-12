import Foundation

public enum MessagePackError: Error, Equatable, Sendable {
    /// The input ended in the middle of a value.
    case truncated(offset: Int)
    /// Byte 0xC1, which the format reserves and never uses.
    case reservedByte(offset: Int)
    /// One value decoded but bytes were left over.
    case trailingBytes(offset: Int)
    /// Containers nested deeper than `MessagePackDecoder.maxDepth`.
    case tooDeep(offset: Int)
}

/// A hand-written MessagePack decoder. It reads exactly one value and
/// requires the input to contain nothing after it.
///
/// Supported: nil, bool, every int and uint width, float 32 and 64, every
/// string width, arrays, maps. Bin and ext values are skipped.
public enum MessagePackDecoder {
    /// Guards against stack overflow on hostile input. Lightroom documents
    /// nest only a few levels. 256 was too deep: throwing from that depth on a
    /// 512 KB background thread stack overflowed in debug builds.
    public static let maxDepth = 64

    public static func decode(_ bytes: [UInt8]) throws -> MessagePackValue {
        try bytes.withUnsafeBufferPointer { try decode($0) }
    }

    public static func decode(_ data: Data) throws -> MessagePackValue {
        try data.withUnsafeBytes { raw in
            try decode(raw.bindMemory(to: UInt8.self))
        }
    }

    public static func decode(_ buffer: UnsafeBufferPointer<UInt8>) throws -> MessagePackValue {
        var reader = Reader(buffer: buffer)
        let value = try reader.readValue(depth: 0)
        guard reader.offset == buffer.count else {
            throw MessagePackError.trailingBytes(offset: reader.offset)
        }
        return value
    }
}

private struct Reader {
    let buffer: UnsafeBufferPointer<UInt8>
    var offset = 0

    init(buffer: UnsafeBufferPointer<UInt8>) {
        self.buffer = buffer
    }

    mutating func readValue(depth: Int) throws -> MessagePackValue {
        let start = offset
        let byte = try readByte()
        switch byte {
        case 0x00...0x7F: return .int(Int64(byte))
        case 0x80...0x8F: return try readMap(count: Int(byte & 0x0F), depth: depth, start: start)
        case 0x90...0x9F: return try readArray(count: Int(byte & 0x0F), depth: depth, start: start)
        case 0xA0...0xBF: return try readString(count: Int(byte & 0x1F))
        case 0xC0: return .nil
        case 0xC1: throw MessagePackError.reservedByte(offset: start)
        case 0xC2: return .bool(false)
        case 0xC3: return .bool(true)
        // bin 8, 16, 32
        case 0xC4: try skip(Int(readUInt8())); return .skipped
        case 0xC5: try skip(Int(readUInt16())); return .skipped
        case 0xC6: try skip(Int(readUInt32())); return .skipped
        // ext 8, 16, 32: length, then a type byte, then the data
        case 0xC7: try skip(Int(readUInt8()) + 1); return .skipped
        case 0xC8: try skip(Int(readUInt16()) + 1); return .skipped
        case 0xC9: try skip(Int(readUInt32()) + 1); return .skipped
        case 0xCA: return .double(Double(Float(bitPattern: try readUInt32())))
        case 0xCB: return .double(Double(bitPattern: try readUInt64()))
        case 0xCC: return .int(Int64(try readUInt8()))
        case 0xCD: return .int(Int64(try readUInt16()))
        case 0xCE: return .int(Int64(try readUInt32()))
        case 0xCF:
            let u = try readUInt64()
            return u <= UInt64(Int64.max) ? .int(Int64(u)) : .uint(u)
        case 0xD0: return .int(Int64(Int8(bitPattern: try readUInt8())))
        case 0xD1: return .int(Int64(Int16(bitPattern: try readUInt16())))
        case 0xD2: return .int(Int64(Int32(bitPattern: try readUInt32())))
        case 0xD3: return .int(Int64(bitPattern: try readUInt64()))
        // fixext 1, 2, 4, 8, 16: a type byte, then the data
        case 0xD4: try skip(1 + 1); return .skipped
        case 0xD5: try skip(1 + 2); return .skipped
        case 0xD6: try skip(1 + 4); return .skipped
        case 0xD7: try skip(1 + 8); return .skipped
        case 0xD8: try skip(1 + 16); return .skipped
        case 0xD9: return try readString(count: Int(readUInt8()))
        case 0xDA: return try readString(count: Int(readUInt16()))
        case 0xDB: return try readString(count: Int(readUInt32()))
        case 0xDC: return try readArray(count: Int(readUInt16()), depth: depth, start: start)
        case 0xDD: return try readArray(count: Int(readUInt32()), depth: depth, start: start)
        case 0xDE: return try readMap(count: Int(readUInt16()), depth: depth, start: start)
        case 0xDF: return try readMap(count: Int(readUInt32()), depth: depth, start: start)
        default: return .int(Int64(Int8(bitPattern: byte))) // 0xE0...0xFF negative fixint
        }
    }

    // MARK: containers

    private mutating func readArray(count: Int, depth: Int, start: Int) throws -> MessagePackValue {
        guard depth < MessagePackDecoder.maxDepth else { throw MessagePackError.tooDeep(offset: start) }
        // Every element takes at least one byte, so a count larger than the
        // remaining input is truncated; checking first avoids a huge allocation.
        guard count <= buffer.count - offset else { throw MessagePackError.truncated(offset: offset) }
        var elements: [MessagePackValue] = []
        elements.reserveCapacity(count)
        for _ in 0..<count {
            elements.append(try readValue(depth: depth + 1))
        }
        return .array(elements)
    }

    private mutating func readMap(count: Int, depth: Int, start: Int) throws -> MessagePackValue {
        guard depth < MessagePackDecoder.maxDepth else { throw MessagePackError.tooDeep(offset: start) }
        guard count * 2 <= buffer.count - offset else { throw MessagePackError.truncated(offset: offset) }
        var map: [String: MessagePackValue] = [:]
        map.reserveCapacity(count)
        for _ in 0..<count {
            let key = try readValue(depth: depth + 1)
            map[Self.keyString(key)] = try readValue(depth: depth + 1)
        }
        return .map(map)
    }

    private static func keyString(_ key: MessagePackValue) -> String {
        switch key {
        case .string(let s): s
        case .int(let i): String(i)
        case .uint(let u): String(u)
        case .double(let d): String(d)
        case .bool(let b): String(b)
        case .nil: "nil"
        case .array, .map, .skipped: String(describing: key)
        }
    }

    // MARK: scalars

    private mutating func readString(count: Int) throws -> MessagePackValue {
        guard count <= buffer.count - offset else { throw MessagePackError.truncated(offset: offset) }
        let slice = UnsafeBufferPointer(rebasing: buffer[offset..<offset + count])
        offset += count
        return .string(String(decoding: slice, as: UTF8.self))
    }

    private mutating func skip(_ count: Int) throws {
        guard count <= buffer.count - offset else { throw MessagePackError.truncated(offset: offset) }
        offset += count
    }

    private mutating func readByte() throws -> UInt8 {
        guard offset < buffer.count else { throw MessagePackError.truncated(offset: offset) }
        defer { offset += 1 }
        return buffer[offset]
    }

    private mutating func readUInt8() throws -> UInt8 { try readByte() }

    private mutating func readUInt16() throws -> UInt16 { UInt16(try readBigEndian(2)) }

    private mutating func readUInt32() throws -> UInt32 { UInt32(try readBigEndian(4)) }

    private mutating func readUInt64() throws -> UInt64 { try readBigEndian(8) }

    private mutating func readBigEndian(_ width: Int) throws -> UInt64 {
        guard width <= buffer.count - offset else { throw MessagePackError.truncated(offset: offset) }
        var result: UInt64 = 0
        for i in 0..<width {
            result = result << 8 | UInt64(buffer[offset + i])
        }
        offset += width
        return result
    }
}
