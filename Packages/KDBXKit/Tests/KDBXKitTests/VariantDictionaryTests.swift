// SPDX-License-Identifier: MPL-2.0
import Testing
@testable import KDBXKit

/// Variant dictionary, built byte by byte from docs/specs/README.md §1.2 (kdbx.html §Variant dictionary):
/// `UInt16 version` (0x0100, high byte critical), then items `type(1) ‖ keyLen(Int32) ‖ key ‖ valLen(Int32) ‖ value`,
/// terminated by a 0x00 byte.
@Suite("Variant dictionary")
struct VariantDictionaryTests {
    /// One item, encoded as the spec lays it out.
    static func item(_ type: UInt8, _ key: String, _ value: [UInt8], keyLength: Int32? = nil, valueLength: Int32? = nil) -> [UInt8] {
        var bytes: [UInt8] = [type]
        let keyBytes = Array(key.utf8)
        bytes.appendLittleEndian(keyLength ?? Int32(keyBytes.count))
        bytes += keyBytes
        bytes.appendLittleEndian(valueLength ?? Int32(value.count))
        return bytes + value
    }

    static func littleEndian<T: FixedWidthInteger>(_ value: T) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.appendLittleEndian(value)
        return bytes
    }

    /// Every type of the spec once, in an arbitrary order (item order is arbitrary, spec §1.2).
    static let everyType: [UInt8] = {
        let items: [[UInt8]] = [
            item(0x04, "u32", littleEndian(UInt32(0xDEAD_BEEF))),
            item(0x05, "u64", littleEndian(UInt64(0x0102_0304_0506_0708))),
            item(0x08, "flag", [0x01]),
            item(0x0C, "i32", littleEndian(Int32(-2))),
            item(0x0D, "i64", littleEndian(Int64(-3))),
            item(0x18, "text", Array("é日本".utf8)),
            item(0x42, "$UUID", [0xC9, 0xD9, 0xF3, 0x9A])
        ]
        return [0x00, 0x01] + Array(items.joined()) + [0x00]
    }()

    @Test("Every spec type is read with its value, in file order")
    func everyTypeIsRead() throws {
        let dictionary = try VariantDictionary(bytes: Self.everyType)
        #expect(dictionary.version == 0x0100)
        #expect(dictionary.items.map(\.key) == ["u32", "u64", "flag", "i32", "i64", "text", "$UUID"])
        #expect(dictionary["u32"] == .uint32(0xDEAD_BEEF))
        #expect(dictionary["u64"] == .uint64(0x0102_0304_0506_0708))
        #expect(dictionary["flag"] == .bool(true))
        #expect(dictionary["i32"] == .int32(-2))
        #expect(dictionary["i64"] == .int64(-3))
        #expect(dictionary["text"] == .string("é日本"))
        #expect(dictionary["$UUID"] == .bytes([0xC9, 0xD9, 0xF3, 0x9A]))
        #expect(dictionary["missing"] == nil)
        #expect(dictionary.unknownItems.isEmpty)
    }

    @Test("Serialisation reproduces the bytes read, byte for byte")
    func roundTrip() throws {
        #expect(try VariantDictionary(bytes: Self.everyType).serialized() == Self.everyType)
    }

    @Test("An empty dictionary is the version and the terminator")
    func empty() throws {
        let dictionary = try VariantDictionary(bytes: [0x00, 0x01, 0x00])
        #expect(dictionary.items.isEmpty)
        #expect(dictionary.serialized() == [0x00, 0x01, 0x00])
    }

    @Test("A higher minor version (low byte) is accepted and kept")
    func minorVersion() throws {
        let bytes: [UInt8] = [0x07, 0x01, 0x00]
        let dictionary = try VariantDictionary(bytes: bytes)
        #expect(dictionary.version == 0x0107)
        #expect(dictionary.serialized() == bytes)
    }

    @Test("An unsupported critical version (high byte) is refused")
    func criticalVersion() {
        #expect(throws: VariantDictionaryError.unsupportedVersion(0x0200)) {
            try VariantDictionary(bytes: [0x00, 0x02, 0x00])
        }
        #expect(throws: VariantDictionaryError.unsupportedVersion(0x0000)) {
            try VariantDictionary(bytes: [0x00, 0x00, 0x00])
        }
    }

    @Test("An unknown value type is kept raw, reported, and written back unchanged (KDBX-NOTES G4)")
    func unknownType() throws {
        let known = Self.item(0x04, "R", Self.littleEndian(UInt32(1)))
        let bytes: [UInt8] = [0x00, 0x01] + Self.item(0x77, "plugin", [9, 8, 7]) + known + [0x00]
        let dictionary = try VariantDictionary(bytes: bytes)
        #expect(dictionary["plugin"] == .unknown(type: 0x77, raw: [9, 8, 7]))
        #expect(dictionary.unknownItems.map(\.key) == ["plugin"])
        #expect(dictionary.serialized() == bytes)
    }

    @Test("Keys are compared by their UTF-8 bytes, not by Unicode canonical equivalence")
    func keysCompareByBytes() throws {
        let composed = "\u{E9}"        // é, one scalar
        let decomposed = "e\u{301}"    // e + combining acute: canonically equal, different bytes
        let bytes: [UInt8] = [0x00, 0x01] + Self.item(0x04, composed, Self.littleEndian(UInt32(1)))
            + Self.item(0x04, decomposed, Self.littleEndian(UInt32(2))) + [0x00]
        let dictionary = try VariantDictionary(bytes: bytes)
        #expect(dictionary.items.count == 2)
        #expect(dictionary[composed] == .uint32(1))
        #expect(dictionary[decomposed] == .uint32(2))
        #expect(dictionary.serialized() == bytes)
        // Values and items that differ only in their bytes are not equal either, so equality means "writes the same".
        #expect(VariantDictionary.Value.string(composed) != .string(decomposed))
        #expect(VariantDictionary.Item(key: composed, value: .bool(true)) != VariantDictionary.Item(key: decomposed, value: .bool(true)))
    }

    @Test("A dictionary built in code serialises to the spec layout")
    func builtInCode() throws {
        let dictionary = try VariantDictionary(items: [.init(key: "R", value: .uint64(6000))])
        #expect(dictionary.serialized() == [0x00, 0x01] + Self.item(0x05, "R", Self.littleEndian(UInt64(6000))) + [0x00])
    }

    @Test("Malformed dictionaries are refused with the reason", arguments: [
        ([0x00], VariantDictionaryError.truncated),
        ([0x00, 0x01], .truncated),
        ([0x00, 0x01] + item(0x04, "k", [1, 2, 3, 4]), .truncated),
        ([0x00, 0x01] + item(0x42, "k", [1, 2], valueLength: 100) + [0x00], .truncated),
        ([0x00, 0x01] + item(0x42, "k", [1], valueLength: -1) + [0x00], .negativeLength),
        ([0x00, 0x01] + item(0x42, "k", [1], keyLength: -5) + [0x00], .negativeLength),
        ([0x00, 0x01] + item(0x42, "k", [1], keyLength: Int32.max) + [0x00], .truncated),
        ([0x00, 0x01] + item(0x04, "k", [1, 2]) + [0x00], .invalidValue(key: "k")),
        ([0x00, 0x01] + item(0x05, "k", [1, 2, 3, 4]) + [0x00], .invalidValue(key: "k")),
        ([0x00, 0x01] + item(0x08, "k", [0x02]) + [0x00], .invalidValue(key: "k")),
        ([0x00, 0x01] + item(0x18, "k", [0xFF, 0xFE]) + [0x00], .invalidValue(key: "k")),
        ([0x00, 0x01, 0x42, 0x01, 0x00, 0x00, 0x00, 0xFF, 0x00, 0x00, 0x00, 0x00, 0x00], .invalidKey),
        ([0x00, 0x01] + item(0x04, "k", [1, 0, 0, 0]) + item(0x04, "k", [2, 0, 0, 0]) + [0x00], .duplicateKey("k")),
        ([0x00, 0x01, 0x00, 0xAA], .trailingBytes)
    ] as [([UInt8], VariantDictionaryError)])
    func malformed(bytes: [UInt8], expected: VariantDictionaryError) {
        #expect(throws: expected) { try VariantDictionary(bytes: bytes) }
    }

    @Test("Building in code refuses duplicate keys and an unsupported version")
    func buildingValidates() {
        #expect(throws: VariantDictionaryError.duplicateKey("a")) {
            try VariantDictionary(items: [.init(key: "a", value: .bool(true)), .init(key: "a", value: .bool(false))])
        }
        #expect(throws: VariantDictionaryError.unsupportedVersion(0x0300)) {
            try VariantDictionary(version: 0x0300, items: [])
        }
        // An "unknown" value disguised as the terminator or as a known type would not write back as it reads.
        #expect(throws: VariantDictionaryError.invalidValue(key: "t")) {
            try VariantDictionary(items: [.init(key: "t", value: .unknown(type: 0x00, raw: []))])
        }
        #expect(throws: VariantDictionaryError.invalidValue(key: "t")) {
            try VariantDictionary(items: [.init(key: "t", value: .unknown(type: 0x04, raw: [1, 0, 0, 0]))])
        }
    }

    @Test("Every truncation of a valid dictionary throws, none traps")
    func everyTruncationThrows() {
        for length in 0..<Self.everyType.count {
            #expect(throws: VariantDictionaryError.self) { try VariantDictionary(bytes: Self.everyType.prefix(length)) }
        }
    }
}
