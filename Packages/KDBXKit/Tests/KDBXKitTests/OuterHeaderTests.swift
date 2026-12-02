// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Outer header, built byte by byte from docs/specs/README.md §1.2 (KDBX 4: `id(1) ‖ Int32 length ‖ value`) and §1.8
/// (KDBX 3.1: 2-byte lengths; IDs 5, 6, 8, 9, 10).
@Suite("Outer header")
struct OuterHeaderTests {
    static let aesCipher: [UInt8] = [0x31, 0xC1, 0xF2, 0xE6, 0xBF, 0x71, 0x43, 0x50, 0xBE, 0x58, 0x05, 0x21, 0x6A, 0xFC, 0x5A, 0xFF]
    static let endValue: [UInt8] = [0x0D, 0x0A, 0x0D, 0x0A]

    static func preamble(major: UInt16, minor: UInt16) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.appendLittleEndian(UInt32(0x9AA2_D903))
        bytes.appendLittleEndian(UInt32(0xB54B_FB67))
        bytes.appendLittleEndian(minor)
        bytes.appendLittleEndian(major)
        return bytes
    }

    /// One KDBX 4 field: Int32 length (kdbx.html §Outer header).
    static func field4(_ id: UInt8, _ value: [UInt8], length: Int32? = nil) -> [UInt8] {
        var bytes: [UInt8] = [id]
        bytes.appendLittleEndian(length ?? Int32(value.count))
        return bytes + value
    }

    /// One KDBX 3.1 field: UInt16 length (kdbx_4.html: "header field lengths were 2 bytes wide").
    static func field3(_ id: UInt8, _ value: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = [id]
        bytes.appendLittleEndian(UInt16(value.count))
        return bytes + value
    }

    static let kdfParameters: [UInt8] = {
        let argon2d: [UInt8] = [0xEF, 0x63, 0x6D, 0xDF, 0x8C, 0x29, 0x44, 0x4B, 0x91, 0xF7, 0xA9, 0xA4, 0x03, 0xE3, 0x0A, 0x0C]
        let uuid = VariantDictionaryTests.item(0x42, "$UUID", argon2d)
        let iterations = VariantDictionaryTests.item(0x05, "I", VariantDictionaryTests.littleEndian(UInt64(2)))
        return [0x00, 0x01] + uuid + iterations + [0x00]
    }()

    static let customData: [UInt8] = [0x00, 0x01] + VariantDictionaryTests.item(0x18, "plugin", Array("x".utf8)) + [0x00]

    /// The fields of a KDBX 4.1 header, in the order given (end field excluded).
    static func kdbx4Fields(compression: [UInt8] = [1, 0, 0, 0], extra: [UInt8] = []) -> [UInt8] {
        field4(2, aesCipher) + field4(3, compression) + field4(4, Array(repeating: 0xA1, count: 32))
            + field4(7, Array(repeating: 0xB2, count: 16)) + field4(11, kdfParameters) + extra
    }

    static func kdbx4(fields: [UInt8] = kdbx4Fields(), end: [UInt8] = field4(0, endValue), tail: [UInt8] = [0xEE, 0xEE]) -> [UInt8] {
        preamble(major: 4, minor: 1) + fields + end + tail
    }

    @Test("KDBX 4 known fields are exposed typed")
    func kdbx4Typed() throws {
        let header = try OuterHeader(bytes: Self.kdbx4(fields: Self.kdbx4Fields(extra: Self.field4(12, Self.customData))))
        #expect(header.version == FormatVersion(major: 4, minor: 1))
        #expect(header.cipherID == UUID(uuidString: "31C1F2E6-BF71-4350-BE58-05216AFC5AFF"))
        #expect(header.compression == .gzip)
        #expect(header.masterSeed == Array(repeating: 0xA1, count: 32))
        #expect(header.encryptionIV == Array(repeating: 0xB2, count: 16))
        #expect(header.kdfParameters?["I"] == .uint64(2))
        #expect(header.kdfParameters?.serialized() == Self.kdfParameters)
        #expect(header.publicCustomData?["plugin"] == .string("x"))
        #expect(header.legacy == nil)
    }

    @Test("Every field is kept raw, in file order, end field and its value included (KDBX-NOTES G4, G5)")
    func rawFieldsInOrder() throws {
        // Unknown ID 0x63 twice, and the fields out of ascending order: read in any order (G5).
        let unknown = Self.field4(0x63, [1, 2, 3]) + Self.field4(0x63, [])
        let fields = Self.field4(7, Array(repeating: 0xB2, count: 12)) + unknown + Self.kdbx4Fields().withoutField(7)
        let header = try OuterHeader(bytes: Self.kdbx4(fields: fields))
        #expect(header.fields.map(\.id) == [7, 0x63, 0x63, 2, 3, 4, 11, 0])
        #expect(header.fields.last?.value == Self.endValue)
        #expect(header.unknownFields == [HeaderField(id: 0x63, value: [1, 2, 3]), HeaderField(id: 0x63, value: [])])
        #expect(header.encryptionIV.count == 12)
    }

    @Test("The header byte range covers the preamble through the end field, not what follows")
    func byteRange() throws {
        let bytes = Self.kdbx4()
        let header = try OuterHeader(bytes: bytes)
        #expect(header.byteRange == 0..<(bytes.count - 2))
        // The raw fields reproduce exactly the bytes of that range.
        let rebuilt = Self.preamble(major: 4, minor: 1) + header.fields.flatMap { Self.field4($0.id, $0.value) }
        #expect(Array(bytes[header.byteRange]) == rebuilt)
    }

    @Test("A slice that does not start at index 0 is read, the byte range is relative to its start")
    func sliceInput() throws {
        let bytes = [0x55, 0x55, 0x55] + Self.kdbx4()
        let header = try OuterHeader(bytes: bytes[3...])
        #expect(header.byteRange == 0..<(bytes.count - 5))
    }

    @Test("Compression none is read; an unknown compression value is refused")
    func compression() throws {
        #expect(try OuterHeader(bytes: Self.kdbx4(fields: Self.kdbx4Fields(compression: [0, 0, 0, 0]))).compression == .none)
        #expect(throws: OuterHeaderError.invalidField(3)) {
            try OuterHeader(bytes: Self.kdbx4(fields: Self.kdbx4Fields(compression: [2, 0, 0, 0])))
        }
    }

    @Test("IDs that are legacy in KDBX 4 are kept as unknown fields, not typed")
    func legacyIDsInKDBX4() throws {
        let header = try OuterHeader(bytes: Self.kdbx4(fields: Self.kdbx4Fields(extra: Self.field4(6, [1, 0, 0, 0, 0, 0, 0, 0]))))
        #expect(header.unknownFields == [HeaderField(id: 6, value: [1, 0, 0, 0, 0, 0, 0, 0])])
        #expect(header.legacy == nil)
    }

    @Test("KDBX 3.1 fields use 2-byte lengths and expose the legacy fields typed")
    func kdbx31() throws {
        let fields = Self.field3(2, Self.aesCipher) + Self.field3(3, [1, 0, 0, 0]) + Self.field3(4, Array(repeating: 4, count: 32))
            + Self.field3(5, Array(repeating: 5, count: 32)) + Self.field3(6, VariantDictionaryTests.littleEndian(UInt64(6000)))
            + Self.field3(7, Array(repeating: 7, count: 16)) + Self.field3(8, Array(repeating: 8, count: 32))
            + Self.field3(9, Array(repeating: 9, count: 32)) + Self.field3(10, [2, 0, 0, 0]) + Self.field3(1, Array("hi".utf8))
            + Self.field3(0, Self.endValue)
        let bytes = Self.preamble(major: 3, minor: 1) + fields + [0xEE]
        let header = try OuterHeader(bytes: bytes)
        #expect(header.version == FormatVersion(major: 3, minor: 1))
        #expect(header.kdfParameters == nil)
        #expect(header.legacy == OuterHeader.Legacy(
            transformSeed: Array(repeating: 5, count: 32), transformRounds: 6000, protectedStreamKey: Array(repeating: 8, count: 32),
            streamStartBytes: Array(repeating: 9, count: 32), innerRandomStreamID: 2))
        #expect(header.unknownFields == [HeaderField(id: 1, value: Array("hi".utf8))])
        #expect(header.byteRange == 0..<(bytes.count - 1))
    }

    @Test("Hostile or broken headers are refused with the reason", arguments: [
        (kdbx4(end: [], tail: []), OuterHeaderError.missingEndOfHeader),
        (kdbx4(end: [], tail: [0x02]), .truncated),
        (kdbx4(end: [0x00, 0x04, 0x00], tail: []), .truncated),
        (kdbx4(end: field4(0, endValue, length: 1000), tail: []), .truncated),
        (kdbx4(end: field4(0, [], length: -1), tail: []), .negativeLength(fieldID: 0)),
        (kdbx4(fields: kdbx4Fields(extra: field4(0x63, [], length: Int32.min))), .negativeLength(fieldID: 0x63)),
        (kdbx4(fields: kdbx4Fields(extra: field4(4, Array(repeating: 0, count: 32)))), .duplicateField(4)),
        (kdbx4(fields: kdbx4Fields(extra: field4(12, customData) + field4(12, customData))), .duplicateField(12)),
        (kdbx4(fields: kdbx4Fields().withoutField(2)), .missingField(2)),
        (kdbx4(fields: kdbx4Fields().withoutField(11)), .missingField(11)),
        (kdbx4(fields: kdbx4Fields().withoutField(2) + field4(2, Array(repeating: 0, count: 15))), .invalidField(2)),
        (kdbx4(fields: kdbx4Fields().withoutField(4) + field4(4, Array(repeating: 0, count: 31))), .invalidField(4)),
        (kdbx4(fields: kdbx4Fields().withoutField(7) + field4(7, Array(repeating: 0, count: 8))), .invalidField(7)),
        (kdbx4(fields: kdbx4Fields().withoutField(11) + field4(11, [0x00, 0x02, 0x00])),
         .variantDictionary(fieldID: 11, .unsupportedVersion(0x0200))),
        (preamble(major: 4, minor: 1).dropLast(), .signature(.truncated))
    ] as [([UInt8], OuterHeaderError)])
    func malformed(bytes: [UInt8], expected: OuterHeaderError) {
        #expect(throws: expected) { try OuterHeader(bytes: bytes) }
    }

    @Test("KDBX 3.1: a repeated comment field (ID 1) is accepted and every copy kept raw (KDBX-NOTES G15)")
    func repeatedComment31() throws {
        let fields = Self.field3(1, [0x61]) + Self.field3(2, Self.aesCipher) + Self.field3(3, [1, 0, 0, 0])
            + Self.field3(4, Array(repeating: 4, count: 32)) + Self.field3(5, Array(repeating: 5, count: 32))
            + Self.field3(6, VariantDictionaryTests.littleEndian(UInt64(1))) + Self.field3(7, Array(repeating: 7, count: 16))
            + Self.field3(8, Array(repeating: 8, count: 32)) + Self.field3(9, Array(repeating: 9, count: 32))
            + Self.field3(10, [2, 0, 0, 0]) + Self.field3(1, [0x62]) + Self.field3(0, Self.endValue)
        let header = try OuterHeader(bytes: Self.preamble(major: 3, minor: 1) + fields)
        #expect(header.unknownFields == [HeaderField(id: 1, value: [0x61]), HeaderField(id: 1, value: [0x62])])
    }

    @Test("KDBX 3.1: a missing legacy field and a short rounds field are refused")
    func malformed31() {
        let base = Self.field3(2, Self.aesCipher) + Self.field3(3, [0, 0, 0, 0]) + Self.field3(4, Array(repeating: 4, count: 32))
            + Self.field3(5, Array(repeating: 5, count: 32)) + Self.field3(7, Array(repeating: 7, count: 16))
            + Self.field3(8, Array(repeating: 8, count: 32)) + Self.field3(9, Array(repeating: 9, count: 32))
            + Self.field3(10, [2, 0, 0, 0])
        #expect(throws: OuterHeaderError.missingField(6)) {
            try OuterHeader(bytes: Self.preamble(major: 3, minor: 1) + base + Self.field3(0, Self.endValue))
        }
        #expect(throws: OuterHeaderError.invalidField(6)) {
            try OuterHeader(bytes: Self.preamble(major: 3, minor: 1) + base + Self.field3(6, [1, 0, 0, 0]) + Self.field3(0, Self.endValue))
        }
    }
}

extension [UInt8] {
    /// Removes the KDBX 4 field with this ID from a sequence of KDBX 4 fields built by the tests.
    func withoutField(_ id: UInt8) -> [UInt8] {
        var reader = ByteReader(self)
        var result: [UInt8] = []
        while let fieldID = reader.read(UInt8.self), let length = reader.read(Int32.self), let value = reader.readBytes(Int(length)) {
            if fieldID != id { result += OuterHeaderTests.field4(fieldID, value) }
        }
        return result
    }
}
