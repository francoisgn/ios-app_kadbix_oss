// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The KDBX 4 inner header (docs/specs/README.md §1.2, https://keepass.info/help/kb/kdbx.html "Inner header"):
/// `t (UInt8) ‖ s (Int32) ‖ V` fields, 0 end, 1 inner stream ID, 2 inner stream key, 3 binary (`flags ‖ content`).
/// Synthetic headers; the fixture files are in `InnerStreamFixtureTests`.
@Suite("KDBX 4 inner header")
struct InnerHeaderTests {
    /// One field: ID, Int32 little-endian length, value.
    static func field(_ id: UInt8, _ value: [UInt8], length: Int32? = nil) -> [UInt8] {
        var bytes = [id]
        bytes.appendLittleEndian(length ?? Int32(value.count))
        return bytes + value
    }

    static func uint32(_ value: UInt32) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.appendLittleEndian(value)
        return bytes
    }

    static let key = [UInt8](0..<64)
    static let streamID = field(1, uint32(3))
    static let streamKey = field(2, key)
    static let end = field(0, [])
    static let xml = Array(utf8: "<?xml version=\"1.0\"?><KeePassFile/>")

    static func parse(_ bytes: [UInt8]) -> Result<InnerHeader, InnerHeaderError> {
        do {
            return .success(try InnerHeader(bytes: bytes))
        } catch {
            return .failure(error)
        }
    }

    static func error(_ bytes: [UInt8]) -> InnerHeaderError? {
        guard case .failure(let error) = parse(bytes) else { return nil }
        return error
    }

    @Test("Minimal header: stream ID, key, end; the XML starts right after the end field")
    func minimal() throws {
        let header = Self.streamID + Self.streamKey + Self.end
        let parsed = try InnerHeader(bytes: header + Self.xml)
        #expect(parsed.streamAlgorithm == .chaCha20)
        #expect(parsed.streamKey == Self.key)
        #expect(parsed.binaries.isEmpty)
        #expect(parsed.unknownFields.isEmpty)
        #expect(parsed.xmlOffset == header.count)
    }

    @Test("Fields are read in any order (pykeepass writes binaries before field 1)", arguments: [
        [0, 1, 2], [2, 1, 0], [1, 0, 2], [2, 0, 1]
    ])
    func anyOrder(order: [Int]) throws {
        let parts = [Self.field(3, [1] + Array(utf8: "a")), Self.streamID, Self.streamKey]
        let header = order.flatMap { parts[$0] } + Self.end
        let parsed = try InnerHeader(bytes: header + Self.xml)
        #expect(parsed.streamAlgorithm == .chaCha20)
        #expect(parsed.streamKey == Self.key)
        #expect(parsed.binaries.map(\.content) == [Array(utf8: "a")])
        #expect(parsed.xmlOffset == header.count)
    }

    @Test("Salsa20 (ID 2) is accepted as well as ChaCha20 (ID 3)")
    func salsa20() throws {
        let parsed = try InnerHeader(bytes: Self.field(1, Self.uint32(2)) + Self.streamKey + Self.end)
        #expect(parsed.streamAlgorithm == .salsa20)
    }

    @Test("Binaries: repeatable, kept in order (the XML refers to them by index), flags byte kept whole")
    func binaries() throws {
        let header = Self.streamID
            + Self.field(3, [0x00] + Array(utf8: "plain"))
            + Self.streamKey
            + Self.field(3, [0x01] + Array(utf8: "protected"))
            + Self.field(3, [0x01] + Array(utf8: "protected")) // identical content: not merged on read (G6)
            + Self.field(3, [0x82]) // empty content, unknown flag bits
            + Self.end
        let parsed = try InnerHeader(bytes: header)
        #expect(parsed.binaries.map(\.flags) == [0x00, 0x01, 0x01, 0x82])
        #expect(parsed.binaries.map(\.protectInMemory) == [false, true, true, false])
        #expect(parsed.binaries.map(\.content) == ["plain", "protected", "protected", ""].map { Array(utf8: $0) })
    }

    @Test("Unknown field IDs are kept raw, in order, repeats included (KDBX-NOTES G4)")
    func unknownFields() throws {
        let header = Self.field(4, [9]) + Self.streamID + Self.field(200, []) + Self.streamKey + Self.field(4, [7, 7]) + Self.end
        let parsed = try InnerHeader(bytes: header)
        #expect(parsed.unknownFields == [HeaderField(id: 4, value: [9]), HeaderField(id: 200, value: []),
                                         HeaderField(id: 4, value: [7, 7])])
    }

    @Test("A non-empty end field is read and its value kept")
    func endValue() throws {
        let parsed = try InnerHeader(bytes: Self.streamID + Self.streamKey + Self.field(0, [0x0D, 0x0A]) + Self.xml)
        #expect(parsed.endValue == [0x0D, 0x0A])
        #expect(parsed.xmlOffset == Self.streamID.count + Self.streamKey.count + 7)
    }

    @Test("Any inner key length is read (kdbx.html: K \"should\" be 64 bytes; both streams hash it)", arguments: [0, 1, 32, 64, 100])
    func anyKeyLength(length: Int) throws {
        let key = [UInt8](repeating: 0xA5, count: length)
        #expect(try InnerHeader(bytes: Self.streamID + Self.field(2, key) + Self.end).streamKey == key)
    }

    @Test("A second stream ID or key is refused: the stream would be ambiguous (G15 rule)")
    func duplicates() {
        #expect(Self.error(Self.streamID + Self.streamKey + Self.streamID + Self.end) == .duplicateField(1))
        #expect(Self.error(Self.streamID + Self.streamKey + Self.streamKey + Self.end) == .duplicateField(2))
    }

    @Test("Stream ID and key are required")
    func missing() {
        #expect(Self.error(Self.streamKey + Self.end) == .missingField(1))
        #expect(Self.error(Self.streamID + Self.end) == .missingField(2))
    }

    @Test("Malformed known fields: stream ID not 4 bytes, binary without its flags byte")
    func invalidFields() {
        #expect(Self.error(Self.field(1, [3]) + Self.streamKey + Self.end) == .invalidField(1))
        #expect(Self.error(Self.field(1, Self.uint32(3) + [0]) + Self.streamKey + Self.end) == .invalidField(1))
        #expect(Self.error(Self.streamID + Self.streamKey + Self.field(3, []) + Self.end) == .invalidField(3))
    }

    @Test("Stream IDs other than 2 and 3 are refused, typed (kdbx.html lists only those two)",
          arguments: [UInt32(0), 1, 4, 0xFFFF_FFFF])
    func unsupportedStream(id: UInt32) {
        #expect(Self.error(Self.field(1, Self.uint32(id)) + Self.streamKey + Self.end) == .unsupportedStreamID(id))
    }

    @Test("Hostile sizes: negative and huge lengths are refused before anything is allocated")
    func hostileSizes() {
        #expect(Self.error(Self.streamID + Self.field(3, [1, 2], length: -1)) == .negativeLength(fieldID: 3))
        #expect(Self.error(Self.streamID + Self.field(3, [1, 2], length: .max)) == .truncated)
        #expect(Self.error(Self.streamID + Self.field(2, [], length: .min)) == .negativeLength(fieldID: 2))
    }

    @Test("Every truncation of a valid header is a typed error, never a crash nor a success")
    func truncations() {
        let header = Self.field(3, [1, 2, 3]) + Self.streamID + Self.streamKey + Self.end
        for length in 0..<header.count {
            let error = Self.error(Array(header.prefix(length)))
            #expect(error == .truncated || error == .missingEndOfHeader, "prefix \(length): \(String(describing: error))")
        }
        #expect(Self.error(Self.streamID + Self.streamKey) == .missingEndOfHeader)
    }

    @Test("Random bytes never crash the parser")
    func randomBytes() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            let length = Int.random(in: 0..<64, using: &generator)
            let bytes = (0..<length).map { _ in UInt8.random(in: 0...255, using: &generator) }
            _ = Self.parse(bytes)
            // A valid prefix followed by noise.
            _ = Self.parse(Self.streamID + bytes)
        }
    }

    @Test("An ArraySlice that does not start at 0 reads the same; offsets are from the slice's start")
    func slice() throws {
        let header = Self.streamID + Self.streamKey + Self.end
        let padded = [0xEE, 0xEE] + header + Self.xml
        let parsed = try InnerHeader(bytes: padded[2...])
        #expect(parsed.xmlOffset == header.count)
    }

    @Test("DecryptedPayload of a KDBX 3.1 file has no inner header")
    func kdbx31() throws {
        let header = try OuterHeader(bytes: OuterHeaderFixtureTests.fixture("keepassxc-2.7.6/password"))
        let payload = DecryptedPayload(header: header, headerHash: [], bytes: Self.streamID + Self.streamKey + Self.end)
        #expect(throws: InnerHeaderError.notKDBX4(header.version)) { try payload.innerHeader() }
    }
}
