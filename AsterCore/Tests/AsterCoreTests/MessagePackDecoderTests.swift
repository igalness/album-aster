import Foundation
import SQLite3
import Testing
@testable import AsterCore

private func decode(_ bytes: [UInt8]) throws -> MessagePackValue {
    try MessagePackDecoder.decode(bytes)
}

@Suite struct MessagePackDecoderTests {
    // MARK: nil and bool

    @Test func decodesNil() throws {
        #expect(try decode([0xC0]) == .nil)
    }

    @Test func decodesBools() throws {
        #expect(try decode([0xC2]) == .bool(false))
        #expect(try decode([0xC3]) == .bool(true))
    }

    // MARK: integers

    @Test func decodesPositiveFixint() throws {
        #expect(try decode([0x00]) == .int(0))
        #expect(try decode([0x7F]) == .int(127))
    }

    @Test func decodesNegativeFixint() throws {
        #expect(try decode([0xFF]) == .int(-1))
        #expect(try decode([0xE0]) == .int(-32))
    }

    @Test func decodesUnsignedInts() throws {
        #expect(try decode([0xCC, 0xFF]) == .int(255))
        #expect(try decode([0xCD, 0x01, 0xF4]) == .int(500))
        #expect(try decode([0xCE, 0x00, 0x12, 0xD6, 0x87]) == .int(1_234_567))
        #expect(try decode([0xCF, 0, 0, 0, 1, 0, 0, 0, 0]) == .int(4_294_967_296))
    }

    @Test func decodesUInt64AboveInt64Max() throws {
        #expect(try decode([0xCF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]) == .uint(UInt64.max))
    }

    @Test func decodesSignedInts() throws {
        #expect(try decode([0xD0, 0x80]) == .int(-128))
        #expect(try decode([0xD1, 0xFF, 0x00]) == .int(-256))
        #expect(try decode([0xD2, 0xFF, 0xFF, 0xFF, 0xFE]) == .int(-2))
        #expect(try decode([0xD3, 0x80, 0, 0, 0, 0, 0, 0, 0]) == .int(Int64.min))
    }

    // MARK: floats

    @Test func decodesFloat32() throws {
        #expect(try decode([0xCA, 0x3F, 0xC0, 0x00, 0x00]) == .double(1.5))
    }

    @Test func decodesFloat64() throws {
        // 41.8131 latitude from the fixture.
        let value = try decode([0xCB, 0x40, 0x44, 0xE8, 0x15, 0x65, 0xC2, 0xD2, 0x78])
        guard case .double(let d) = value else { Issue.record("not a double: \(value)"); return }
        #expect(abs(d - 41.8131) < 0.0001)
    }

    // MARK: strings

    @Test func decodesFixstr() throws {
        #expect(try decode([0xA0]) == .string(""))
        #expect(try decode([0xA3, 0x61, 0x75, 0x78]) == .string("aux"))
    }

    @Test func decodesStr8Str16Str32() throws {
        #expect(try decode([0xD9, 0x02, 0x68, 0x69]) == .string("hi"))
        #expect(try decode([0xDA, 0x00, 0x02, 0x68, 0x69]) == .string("hi"))
        #expect(try decode([0xDB, 0x00, 0x00, 0x00, 0x02, 0x68, 0x69]) == .string("hi"))
    }

    @Test func decodesUTF8() throws {
        let bytes = Array("Ελλάδα".utf8)
        #expect(try decode([0xA0 | UInt8(bytes.count)] + bytes) == .string("Ελλάδα"))
    }

    // MARK: arrays

    @Test func decodesFixarray() throws {
        #expect(try decode([0x90]) == .array([]))
        #expect(try decode([0x92, 0xCD, 0x01, 0xF4, 0x0A]) == .array([.int(500), .int(10)]))
    }

    @Test func decodesArray16And32() throws {
        #expect(try decode([0xDC, 0x00, 0x02, 0xC3, 0xC0]) == .array([.bool(true), .nil]))
        #expect(try decode([0xDD, 0x00, 0x00, 0x00, 0x01, 0x05]) == .array([.int(5)]))
    }

    // MARK: maps

    @Test func decodesFixmap() throws {
        #expect(try decode([0x80]) == .map([:]))
        let value = try decode([0x81, 0xA1, 0x61, 0x01])
        #expect(value == .map(["a": .int(1)]))
        #expect(value["a"] == .int(1))
    }

    @Test func decodesMap16And32() throws {
        #expect(try decode([0xDE, 0x00, 0x01, 0xA1, 0x61, 0xC2]) == .map(["a": .bool(false)]))
        #expect(try decode([0xDF, 0x00, 0x00, 0x00, 0x01, 0xA1, 0x62, 0x07]) == .map(["b": .int(7)]))
    }

    @Test func nonStringMapKeysBecomeStrings() throws {
        // { 1: "x" }
        #expect(try decode([0x81, 0x01, 0xA1, 0x78]) == .map(["1": .string("x")]))
    }

    @Test func nestedLookup() throws {
        // { "xmp": { "tiff": { "Make": "Apple" } } }
        var bytes: [UInt8] = [0x81, 0xA3]
        bytes += Array("xmp".utf8)
        bytes += [0x81, 0xA4]
        bytes += Array("tiff".utf8)
        bytes += [0x81, 0xA4]
        bytes += Array("Make".utf8)
        bytes += [0xA5]
        bytes += Array("Apple".utf8)
        let value = try decode(bytes)
        #expect(value["xmp"]["tiff"]["Make"].stringValue == "Apple")
        #expect(value["xmp"]["missing"]["Make"] == .nil)
    }

    // MARK: bin and ext are skipped

    @Test func skipsBin() throws {
        #expect(try decode([0xC4, 0x02, 0xAA, 0xBB]) == .skipped)
        #expect(try decode([0xC5, 0x00, 0x01, 0xAA]) == .skipped)
        #expect(try decode([0xC6, 0x00, 0x00, 0x00, 0x01, 0xAA]) == .skipped)
    }

    @Test func skipsExt() throws {
        #expect(try decode([0xD4, 0x01, 0xAA]) == .skipped)
        #expect(try decode([0xD5, 0x01, 0xAA, 0xBB]) == .skipped)
        #expect(try decode([0xD6, 0x01] + [UInt8](repeating: 0, count: 4)) == .skipped)
        #expect(try decode([0xD7, 0x01] + [UInt8](repeating: 0, count: 8)) == .skipped)
        #expect(try decode([0xD8, 0x01] + [UInt8](repeating: 0, count: 16)) == .skipped)
        #expect(try decode([0xC7, 0x02, 0x01, 0xAA, 0xBB]) == .skipped)
        #expect(try decode([0xC8, 0x00, 0x01, 0x01, 0xAA]) == .skipped)
        #expect(try decode([0xC9, 0x00, 0x00, 0x00, 0x01, 0x01, 0xAA]) == .skipped)
    }

    @Test func skippedValuesInsideContainersKeepPosition() throws {
        // [bin8(2 bytes), 5]
        #expect(try decode([0x92, 0xC4, 0x02, 0xAA, 0xBB, 0x05]) == .array([.skipped, .int(5)]))
    }

    // MARK: accessors

    @Test func numericAccessors() throws {
        #expect(MessagePackValue.int(50).doubleValue == 50)
        #expect(MessagePackValue.double(1.5).doubleValue == 1.5)
        #expect(MessagePackValue.int(50).intValue == 50)
        #expect(MessagePackValue.string("x").doubleValue == nil)
    }

    @Test func rationalAccessor() throws {
        #expect(MessagePackValue.array([.int(500), .int(10)]).rationalValue == 50)
        #expect(MessagePackValue.array([.int(1), .int(0)]).rationalValue == nil)
        #expect(MessagePackValue.int(35).rationalValue == 35)
    }

    // MARK: errors

    @Test func rejectsTruncatedInput() {
        #expect(throws: MessagePackError.self) { try decode([]) }
        #expect(throws: MessagePackError.self) { try decode([0xCD, 0x01]) }
        #expect(throws: MessagePackError.self) { try decode([0xA3, 0x61]) }
        #expect(throws: MessagePackError.self) { try decode([0x92, 0x01]) }
        #expect(throws: MessagePackError.self) { try decode([0xC4, 0x05, 0x00]) }
    }

    @Test func rejectsReservedByte() {
        #expect(throws: MessagePackError.self) { try decode([0xC1]) }
    }

    @Test func rejectsTrailingBytes() {
        #expect(throws: MessagePackError.self) { try decode([0x01, 0x02]) }
    }

    @Test func rejectsExcessiveNesting() {
        let bytes = [UInt8](repeating: 0x91, count: 10_000) + [0xC0]
        #expect(throws: MessagePackError.self) { try decode(bytes) }
    }

    /// Importers decode on background threads, which get 512 KB of stack.
    /// Input nested right up to the limit must decode there without
    /// overflowing, in debug builds too.
    @Test func maximumNestingFitsInABackgroundThreadStack() async throws {
        let depth = MessagePackDecoder.maxDepth
        let bytes = [UInt8](repeating: 0x91, count: depth) + [0xC0]
        let succeeded = await withCheckedContinuation { continuation in
            let thread = Thread {
                continuation.resume(returning: (try? MessagePackDecoder.decode(bytes)) != nil)
            }
            thread.stackSize = 512 * 1024
            thread.start()
        }
        #expect(succeeded)
    }

    // MARK: fixture

    @Test func decodesAllFixtureRevisions() throws {
        var db: OpaquePointer?
        let uri = "file:\(Fixture.catalog.path(percentEncoded: true))?mode=ro&immutable=1"
        #expect(sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK)
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        #expect(sqlite3_prepare_v2(db, "SELECT content FROM revs", -1, &stmt, nil) == SQLITE_OK)
        defer { sqlite3_finalize(stmt) }

        var decoded = 0
        while sqlite3_step(stmt) == SQLITE_ROW {
            let count = Int(sqlite3_column_bytes(stmt, 0))
            let pointer = sqlite3_column_blob(stmt, 0)!.assumingMemoryBound(to: UInt8.self)
            let value = try MessagePackDecoder.decode(UnsafeBufferPointer(start: pointer, count: count))
            #expect(value["type"].stringValue != nil)
            decoded += 1
        }
        #expect(decoded == 15)
    }
}
