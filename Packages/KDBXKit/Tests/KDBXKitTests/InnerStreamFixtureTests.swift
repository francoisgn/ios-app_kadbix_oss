// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The inner header and the inner random stream on files written by pykeepass 4.2.0 and KeePassXC 2.7.6 (black box,
/// Fixtures/pykeepass/MANIFEST.md), and on synthetic streams made with pycryptodome. Expected values are read from
/// Fixtures/vectors/inner-stream.json (generator beside it).
///
/// The protected values are found with a minimal, test-only scan of `<Key>…</Key><Value Protected="True">…</Value>` in
/// the XML text: enough to prove the stream (one instance, document order: KDBX-NOTES G7, G10, lesson K5). It is not
/// an XML reader; LOT-010 owns that.
@Suite("Inner random stream on fixtures")
struct InnerStreamFixtureTests {
    private typealias Backend = PlatformCrypto

    static let vectors = TestVectors.load("inner-stream")

    static func group(_ name: String) -> [TestVector] {
        vectors.filter { $0.string("group") == name }
    }

    /// One fixture and the writer whose protected-value order it follows.
    struct Fixture: Sendable, CustomTestStringConvertible {
        let file: KDBXFileTests.Fixture
        let writer: String
        var testDescription: String { file.name }
    }

    static let fixtures = KDBXFileTests.all.map { Fixture(file: $0, writer: "pykeepass") }
        + [Fixture(file: .init(name: "kdbx40-aeskdf-twofish-nocompress", keyFile: nil), writer: "keepassxc")]

    /// The decrypted payload. The Twofish file is re-saved by KeePassXC (MANIFEST.md); Twofish is not wired into
    /// `KDBXFile` yet (#64), so its payload is decrypted here from the same LOT-008 and LOT-019 pieces.
    static func payload(_ fixture: Fixture) throws -> DecryptedPayload {
        let data = try fixture.file.data()
        let header = try OuterHeader(bytes: data)
        guard fixture.writer == "keepassxc" else {
            return try KDBXFile.decryptPayload(from: data, key: fixture.file.key(), options: .tests())
        }
        let keys = try KDBXFile.deriveKeys(header: header, key: fixture.file.key(), options: .tests())
        let ciphertext = try HMACBlockStream.decode(
            data[(header.byteRange.upperBound + KDBXFile.headerAuthenticationLength)...], keys: keys, shouldCancel: { false })
        let plaintext = try Twofish(key: keys.cipherKey).cbcDecrypt(ciphertext, iv: header.encryptionIV)
        return DecryptedPayload(header: header, headerHash: PlatformCrypto.sha256(Array(data[header.byteRange])), bytes: plaintext)
    }

    /// Test-only scan: every protected value in document order, as (key, Base64 text); nil if one `Protected="True"`
    /// does not follow a `<Key>` (the scan would then skip a value and prove nothing).
    static func protectedValues(_ xml: String) -> [(key: String, base64: String)]? {
        let pattern = /<Key>([^<]*)<\/Key>\s*<Value Protected="True"(?:\s*\/>|>([^<]*)<\/Value>)/
        let values = xml.matches(of: pattern).map { (key: String($0.output.1), base64: String($0.output.2 ?? "")) }
        return values.count == xml.matches(of: /Protected="True"/).count ? values : nil
    }

    static func xml(_ payload: DecryptedPayload, header: InnerHeader) -> String {
        String(bytes: payload.bytes[header.xmlOffset...], encoding: .utf8) ?? ""
    }

    @Test("Vector file: provenance, 1 binary, 7 pykeepass and 8 KeePassXC protected values, 2 × 5 synthetic")
    func vectorCount() {
        #expect(Self.vectors.count == 27)
        #expect(Self.group("binary").count == 1)
        #expect(Self.group("protected-pykeepass").count == 7)
        #expect(Self.group("protected-keepassxc").count == 8)
        #expect(Self.group("synthetic-salsa20").count == 5)
        #expect(Self.group("synthetic-chacha20").count == 5)
    }

    @Test("Inner header of every fixture: ChaCha20 stream, 64-byte key, note.txt in the binary pool, XML after it",
          arguments: fixtures)
    func innerHeader(fixture: Fixture) throws {
        let payload = try Self.payload(fixture)
        let header = try payload.innerHeader()
        #expect(header.streamAlgorithm == .chaCha20)
        #expect(header.streamKey.count == 64)
        #expect(header.unknownFields.isEmpty)
        #expect(header.endValue.isEmpty)
        let attachment = try #require(Self.group("binary").first)
        #expect(header.binaries.map(\.content) == [attachment.hex("content")])
        #expect(header.binaries.map { Int($0.flags) } == [attachment.int("flags")])
        #expect(header.binaries.first?.protectInMemory == true)
        let xml = Self.xml(payload, header: header)
        // KeePassXC writes an XML declaration, pykeepass does not.
        let startsDocument = xml.hasPrefix("<?xml") || xml.hasPrefix("<KeePassFile>")
        #expect(startsDocument)
        #expect(xml.hasSuffix("</KeePassFile>") || xml.hasSuffix("</KeePassFile>\n"))
    }

    @Test("Every protected value decodes, in document order, with one stream from counter 0 (G7 inner, G10, K5)",
          arguments: fixtures)
    func protectedValues(fixture: Fixture) throws {
        let payload = try Self.payload(fixture)
        let header = try payload.innerHeader()
        let values = try #require(Self.protectedValues(Self.xml(payload, header: header)))
        let expected = Self.group("protected-\(fixture.writer)")
        #expect(values.count == expected.count)
        let stream = try header.makeInnerRandomStream()
        for (value, vector) in zip(values, expected) {
            #expect(value.key == vector.string("key"), "\(vector.string("id"))")
            let plaintext = try stream.unprotect(value.base64).bytes
            #expect(String(bytes: plaintext, encoding: .utf8) == vector.string("text"), "\(vector.string("id"))")
        }
    }

    @Test("Inner ChaCha20 counter 1 does not give the first protected value: the counter is 0 (G7 inner)",
          arguments: fixtures)
    func chaCha20InnerCounter(fixture: Fixture) throws {
        let payload = try Self.payload(fixture)
        let header = try payload.innerHeader()
        let values = try #require(Self.protectedValues(Self.xml(payload, header: header)))
        let expected = Self.group("protected-\(fixture.writer)")
        // The first non-empty value: from the start of the stream (empty values consume nothing).
        let index = try #require(expected.firstIndex { !$0.string("text").isEmpty })
        var ciphertext = try #require(Data(base64Encoded: values[index].base64)).map { $0 }
        let hash = Backend.sha512(header.streamKey)
        try ChaCha20(key: Array(hash[0..<32]), nonce: Array(hash[32..<44]), counter: 1).xor(&ciphertext)
        #expect(String(bytes: ciphertext, encoding: .utf8) != expected[index].string("text"))
    }

    @Test("Skipping one protected value garbles the next one (K5): the stream is shared, never reset")
    func skippingGarbles() throws {
        let fixture = Self.fixtures[0]
        let payload = try Self.payload(fixture)
        let header = try payload.innerHeader()
        let values = try #require(Self.protectedValues(Self.xml(payload, header: header)))
        let expected = Self.group("protected-\(fixture.writer)")
        let stream = try header.makeInnerRandomStream()
        // values[0] is empty for pykeepass; skip values[1] and read values[2].
        try #require(values.count > 2 && !values[1].base64.isEmpty)
        let plaintext = try stream.unprotect(values[2].base64).bytes
        #expect(String(bytes: plaintext, encoding: .utf8) != expected[2].string("text"))
    }

    // MARK: - Synthetic streams (pycryptodome)

    @Test("Synthetic streams decode in order: Salsa20 (ID 2, KDBX 3.1 default) and ChaCha20 (ID 3)",
          arguments: ["synthetic-salsa20", "synthetic-chacha20"])
    func synthetic(group: String) throws {
        let vectors = Self.group(group)
        try #require(vectors.count == 5)
        let first = try #require(vectors.first)
        let stream = try InnerRandomStream(id: UInt32(first.int("stream-id")), key: first.hex("key"))
        for vector in vectors {
            #expect(try stream.unprotect(vector.string("base64")).bytes == Array(utf8: vector.string("text")), "\(vector.string("id"))")
        }
    }

    @Test("ASCII white space around and inside the Base64 is ignored, as the .NET decoder KeePass uses does (G10)")
    func whitespace() throws {
        let vectors = Self.group("synthetic-chacha20")
        try #require(vectors.count == 5)
        let stream = try InnerRandomStream(id: UInt32(vectors[0].int("stream-id")), key: vectors[0].hex("key"))
        let padded = "\n\t  " + vectors[0].string("base64") + " \r\n"
        #expect(try stream.unprotect(padded).bytes == Array(utf8: vectors[0].string("text")))
        #expect(try stream.unprotect(" \n ").bytes.isEmpty) // the empty value of vectors[1]
        // Wrapped every 4 characters, as a writer folding long lines might.
        let base64 = Array(vectors[2].string("base64"))
        let wrapped = stride(from: 0, to: base64.count, by: 4).map { String(base64[$0..<min($0 + 4, base64.count)]) }
            .joined(separator: "\r\n\t ")
        #expect(try stream.unprotect(wrapped).bytes == Array(utf8: vectors[2].string("text")))
    }

    @Test("Protected plaintext comes back in wipeable storage (AGENTS.md §3.8)")
    func plaintextIsWipeable() throws {
        let vectors = Self.group("synthetic-salsa20")
        let first = try #require(vectors.first)
        let stream = try InnerRandomStream(id: UInt32(first.int("stream-id")), key: first.hex("key"))
        let secret: SecretBytes = try stream.unprotect(first.string("base64"))
        #expect(secret.bytes == Array(utf8: first.string("text")))
        secret.wipe()
        #expect(secret.bytes.allSatisfy { $0 == 0 })
    }

    @Test("Invalid Base64 is a typed error and consumes no keystream")
    func invalidBase64() throws {
        let vectors = Self.group("synthetic-salsa20")
        let first = try #require(vectors.first)
        let stream = try InnerRandomStream(id: UInt32(first.int("stream-id")), key: first.hex("key"))
        #expect(throws: InnerRandomStreamError.invalidBase64) { try stream.unprotect("not base64!") }
        #expect(throws: InnerRandomStreamError.invalidBase64) { try stream.unprotect("QUJD=RA==") }
        #expect(try stream.unprotect(first.string("base64")).bytes == Array(utf8: first.string("text")))
    }

    @Test("Stream IDs other than 2 and 3 are refused, typed", arguments: [UInt32(0), 1, 4, 0xFFFF_FFFF])
    func unsupported(id: UInt32) {
        #expect(throws: InnerRandomStreamError.unsupportedStreamID(id)) { try InnerRandomStream(id: id, key: []) }
    }
}
