// SPDX-License-Identifier: MPL-2.0
import Foundation
import Synchronization
import Testing
@testable import KDBXKit

/// From a KDBX 3.1 file and a composite key to the decrypted XML (docs/specs/README.md §1.8, KDBX-NOTES G1): AES-KDF
/// from header fields 5/6, AES-256-CBC, stream start bytes (field 9), hashed block stream, GZip. Black box: the
/// KeePassXC 2.7.6 fixtures (Fixtures/keepassxc-2.7.6/MANIFEST.md); the password is read from
/// Fixtures/vectors/composite-key.json.
///
/// The fixtures use 4 to 6 million AES-KDF rounds (about 15 s each in a Linux debug build): each file costs one KDF
/// per run. The key-file fixtures are opened through the public entry point; the two password fixtures, which the
/// tamper tests use, derive T once (cached here, never in production code) and go through the stages after the KDF.
///
/// The suite's time limit is only there to name a test that hangs; no test asserts a duration (#157).
@Suite("KDBX 3.1 payload", .timeLimit(.minutes(10)))
struct KDBX3FileTests {
    private typealias Backend = PlatformCrypto

    /// One KeePassXC fixture and its key components (MANIFEST.md).
    struct Fixture: Sendable, CustomTestStringConvertible {
        let name: String
        let usesPassword: Bool
        let keyFile: String?
        let fullContent: Bool
        var testDescription: String { name }

        func data() throws -> Data {
            try OuterHeaderFixtureTests.fixture("keepassxc-2.7.6/\(name)")
        }

        func key(password: String? = nil) throws -> CompositeKey {
            let keyFile = try keyFile.map { try CompositeKeyTests.keyFile("keepassxc-2.7.6/\($0)") }
            let password = usesPassword ? try (password ?? CompositeKeyTests.password()) : nil
            return try CompositeKey(password: password, keyFile: keyFile)
        }
    }

    static let password = Fixture(name: "password", usesPassword: true, keyFile: nil, fullContent: true)
    static let passwordAndKeyFile = Fixture(
        name: "password-and-keyfile", usesPassword: true, keyFile: "password-and-keyfile.keyx", fullContent: true)
    static let keyFileOnly = Fixture(name: "keyfile-only", usesPassword: false, keyFile: "keyfile-only.keyx", fullContent: false)
    static let empty = Fixture(name: "empty", usesPassword: true, keyFile: nil, fullContent: false)
    static let all = [password, passwordAndKeyFile, keyFileOnly, empty]

    /// T of the fixtures the tamper tests use, each derived once per run (a lazy static: concurrent tests wait for the
    /// one derivation, and the two fixtures derive in parallel).
    private enum Derived {
        static let password = derive(KDBX3FileTests.password)
        static let empty = derive(KDBX3FileTests.empty)

        static func derive(_ fixture: Fixture) -> [UInt8]? {
            try? KDBX3Payload.transformedKey(header: OuterHeader(bytes: fixture.data()), key: fixture.key(), options: .tests())
        }
    }

    /// Fixtures whose T is cached.
    static let cached = [password, empty]

    static func transformedKey(_ fixture: Fixture) throws -> [UInt8] {
        let transformed = switch fixture.name {
        case password.name: Derived.password
        case empty.name: Derived.empty
        default: [UInt8]?.none
        }
        return try #require(transformed, "no cached T for \(fixture.name)")
    }

    /// The stages after the KDF, with the fixture's cached T (the header of `data` is parsed again: tampering shows).
    static func open(
        _ data: Data, fixture: Fixture = password, options: KDBXOpenOptions = .tests()
    ) throws -> Result<DecryptedPayload, KDBXError> {
        let transformed = try transformedKey(fixture)
        do {
            let header = try OuterHeader(bytes: data)
            return .success(try KDBX3Payload.decryptPayload(from: data, header: header, transformedKey: transformed, options: options))
        } catch let error as OuterHeaderError {
            return .failure(.header(error))
        } catch let error as KDBXError {
            return .failure(error)
        }
    }

    static func error(_ data: Data, fixture: Fixture = password, options: KDBXOpenOptions = .tests()) throws -> KDBXError? {
        guard case .failure(let error) = try open(data, fixture: fixture, options: options) else { return nil }
        return error
    }

    /// The public entry point with a throwaway key: for the refusals that must come before the KDF. `shouldCancel` is
    /// first asked right before the KDF, and here it always says yes: an open that gets that far gives `.cancelled`
    /// (`cancellation` checks it on a valid file), so any other error came before the KDF.
    static func errorBeforeKDF(_ data: Data) throws -> KDBXError? {
        do {
            _ = try KDBXFile.decryptPayload(
                from: data, key: CompositeKey(password: "", keyFile: nil), options: .tests(shouldCancel: { true }))
            return nil
        } catch let error as KDBXError {
            return error
        }
    }

    static func flipped(_ data: Data, at offset: Int) -> Data {
        KDBXFileTests.flipped(data, at: offset)
    }

    static func xmlText(_ payload: DecryptedPayload) -> String {
        String(bytes: payload.bytes, encoding: .utf8) ?? ""
    }

    // MARK: - Fixtures open (black box: G1, G2 with millions of rounds, G3 XML key files)

    @Test("Every KeePassXC 3.1 fixture opens to its XML: password, password + XML key file, key file only, empty",
          arguments: all)
    func fixtureOpens(fixture: Fixture) throws {
        let data = try fixture.data()
        // One KDF per fixture: the public entry point, or the cached T for the fixtures the tamper tests share.
        let payload = Self.cached.contains { $0.name == fixture.name }
            ? try Self.open(data, fixture: fixture).get()
            : try KDBXFile.decryptPayload(from: data, key: fixture.key(), options: .tests())
        let header = try OuterHeader(bytes: data)
        #expect(payload.header == header)
        let text = Self.xmlText(payload)
        #expect(text.hasPrefix("<?xml") || text.hasPrefix("<KeePassFile"))
        #expect(text.contains("<KeePassFile"))
        #expect(text.contains("</KeePassFile>"))
        if fixture.fullContent {
            for expected in ["Sample login", "KeePass TOTP fields", "Empty password entry", "Banking", "Nested"] {
                #expect(text.contains(expected), "XML lacks \(expected)")
            }
        }
        // K8: the SHA-256 of the outer header, for LOT-010 to compare with Meta/HeaderHash. Black box (derived G1.6):
        // the XML carries it, Base64, over the bytes from the first signature byte through the end-of-header field.
        #expect(payload.headerHash == Backend.sha256(Array(data[header.byteRange])))
        #expect(text.contains("<HeaderHash>\(Data(payload.headerHash).base64EncodedString())</HeaderHash>"))
        // The inner stream parameters stay in the outer header in 3.1 (§1.8); derived G1.2: Salsa20 (2), 32-byte key.
        #expect(payload.legacyInnerStreamID == 2)
        #expect(payload.legacyInnerStreamKey == header.legacy?.protectedStreamKey)
        #expect(payload.legacyInnerStreamKey?.count == 32)
        #expect(try payload.makeLegacyInnerRandomStream()?.algorithm == .salsa20)
    }

    @Test("Black box, derived G1.3 and G1.4: the plaintext starts with field 9, then one data block and the final block")
    func plaintextLayout() throws {
        let data = try Self.password.data()
        let header = try OuterHeader(bytes: data)
        let legacy = try #require(header.legacy)
        let cipherKey = KDBX4Keys(seed: header.masterSeed, transformedKey: try Self.transformedKey(Self.password)).cipherKey
        let plaintext = try Backend.aes256CBCDecrypt(Array(data[header.byteRange.upperBound...]), key: cipherKey, iv: header.encryptionIV)
        #expect(Array(plaintext.prefix(32)) == legacy.streamStartBytes)
        var reader = ByteReader(plaintext.dropFirst(32))
        #expect(reader.read(UInt32.self) == 0)
        let hash = reader.readBytes(32)
        let size = Int(reader.read(Int32.self) ?? -1)
        let block = reader.readBytes(size) ?? []
        #expect(block.count == size)
        #expect(hash == Backend.sha256(block))
        #expect(Array(block.prefix(2)) == [0x1F, 0x8B])
        #expect(reader.read(UInt32.self) == 1)
        #expect(reader.readBytes(32) == [UInt8](repeating: 0, count: 32))
        #expect(reader.read(Int32.self) == 0)
        #expect(reader.remaining == 0)
    }

    // MARK: - Wrong key

    @Test("Missing key file, through the public entry point: wrongKeyOrCorrupted (stream start bytes or padding)")
    func wrongKey() throws {
        // One KDF; any other wrong key only changes T, which `wrongTransformedKey` covers without a KDF.
        let data = try Self.passwordAndKeyFile.data()
        let passwordOnly = try CompositeKey(password: CompositeKeyTests.password(), keyFile: nil)
        #expect(throws: KDBXError.wrongKeyOrCorrupted) { try KDBXFile.decryptPayload(from: data, key: passwordOnly, options: .tests()) }
    }

    @Test("Any other transformed key (what a wrong password gives): wrongKeyOrCorrupted", arguments: cached)
    func wrongTransformedKey(fixture: Fixture) throws {
        let data = try fixture.data()
        var transformed = try Self.transformedKey(fixture)
        transformed[0] ^= 0x01
        #expect(throws: KDBXError.wrongKeyOrCorrupted) {
            try KDBX3Payload.decryptPayload(from: data, header: OuterHeader(bytes: data), transformedKey: transformed, options: .tests())
        }
    }

    // MARK: - Tampering (cached T)

    @Test("A flipped byte in the master seed, the IV, the stream start bytes: wrongKeyOrCorrupted")
    func headerTampering() throws {
        let data = try Self.password.data()
        let header = try OuterHeader(bytes: data)
        let legacy = try #require(header.legacy)
        // The untouched file opens with this T: each refusal below is the tampering's, not a wrong cached key.
        #expect(try Self.error(data) == nil)
        for value in [header.masterSeed, header.encryptionIV, legacy.streamStartBytes] {
            let offset = try #require(data.firstRange(of: Data(value))?.lowerBound)
            #expect(try Self.error(Self.flipped(data, at: offset + 5)) == .wrongKeyOrCorrupted)
        }
    }

    @Test("K8: a header byte no key covers (end-of-header data) still decrypts, but the header hash changes for LOT-010")
    func headerHashCatchesWhatTheKeyDoesNot() throws {
        let data = try Self.password.data()
        let end = try OuterHeader(bytes: data).byteRange.upperBound
        let original = try Self.open(data).get()
        let tampered = try Self.open(Self.flipped(data, at: end - 1)).get()
        #expect(tampered.bytes == original.bytes)
        #expect(tampered.headerHash != original.headerHash)
        #expect(!Self.xmlText(tampered).contains("<HeaderHash>\(Data(tampered.headerHash).base64EncodedString())</HeaderHash>"))
    }

    @Test("A flipped ciphertext byte: start bytes (first blocks), a block hash (middle), padding (last): typed errors")
    func ciphertextTampering() throws {
        let data = try Self.password.data()
        let start = try OuterHeader(bytes: data).byteRange.upperBound
        #expect(try Self.error(data) == nil)
        #expect(try Self.error(Self.flipped(data, at: start)) == .wrongKeyOrCorrupted)
        #expect(try Self.error(Self.flipped(data, at: start + 16)) == .wrongKeyOrCorrupted)
        // Plaintext bytes 96... are block 0's data (32 start bytes, 40 bytes of framing, then data).
        #expect(try Self.error(Self.flipped(data, at: start + 96)) == .hashedBlockStream(.hashMismatch(blockIndex: 0)))
        #expect(try Self.error(Self.flipped(data, at: data.count - 1)) == .wrongKeyOrCorrupted)
    }

    @Test("Every ciphertext byte is checked: a flipped bit at any sampled offset, or any cut, fails with a typed error",
          arguments: [password, empty])
    func everyByteChecked(fixture: Fixture) throws {
        let data = try fixture.data()
        let start = try OuterHeader(bytes: data).byteRange.upperBound
        #expect(try Self.error(data, fixture: fixture) == nil)
        for offset in stride(from: start, to: data.count, by: 3) {
            guard try Self.error(Self.flipped(data, at: offset), fixture: fixture) != nil else {
                Issue.record("flipped byte at \(offset) opened")
                continue
            }
        }
        for length in stride(from: 0, to: data.count, by: 7) {
            guard try Self.error(data.prefix(length), fixture: fixture) != nil else {
                Issue.record("file cut at \(length) opened")
                continue
            }
        }
    }

    // MARK: - Refusals before the KDF

    @Test("Truncated files: in the header, no ciphertext, ciphertext not whole blocks; refused before the KDF")
    func truncated() throws {
        let data = try Self.password.data()
        let end = try OuterHeader(bytes: data).byteRange.upperBound
        #expect(try Self.errorBeforeKDF(data.prefix(11)) == .header(.signature(.truncated)))
        #expect(try Self.errorBeforeKDF(data.prefix(20)) == .header(.truncated))
        #expect(try Self.errorBeforeKDF(data.prefix(end)) == .truncated)
        #expect(try Self.errorBeforeKDF(data.prefix(end + 17)) == .truncated)
        #expect(try Self.errorBeforeKDF(data.prefix(data.count - 1)) == .truncated)
        #expect(try Self.errorBeforeKDF(data + [0]) == .truncated)
        // Whole blocks but cut: the padding is lost, which no key can tell from a wrong key.
        #expect(try Self.error(data.prefix(data.count - 16)) == .wrongKeyOrCorrupted)
    }

    /// `data` with the 3.1 header field `id` replaced by `value` (UInt16 length, §1.8); nothing else changes.
    static func replacingField(_ data: Data, id: UInt8, with value: [UInt8]) throws -> Data {
        let header = try OuterHeader(bytes: data)
        var bytes = Array(data.prefix(FileSignature.byteCount))
        for field in header.fields {
            let fieldValue = field.id == id ? value : field.value
            bytes.append(field.id)
            bytes.appendLittleEndian(UInt16(fieldValue.count))
            bytes += fieldValue
        }
        return Data(bytes) + data[header.byteRange.upperBound...]
    }

    @Test("Stream start bytes and transform seed must be 32 bytes; cipher must be AES-256: refused before the KDF")
    func headerFieldsBeforeKDF() throws {
        let data = try Self.password.data()
        let legacy = try #require(try OuterHeader(bytes: data).legacy)
        #expect(try Self.errorBeforeKDF(Self.replacingField(data, id: 9, with: Array(legacy.streamStartBytes.prefix(31))))
            == .header(.invalidField(9)))
        #expect(try Self.errorBeforeKDF(Self.replacingField(data, id: 9, with: [])) == .header(.invalidField(9)))
        #expect(try Self.errorBeforeKDF(Self.replacingField(data, id: 5, with: legacy.transformSeed + [0]))
            == .header(.invalidField(5)))
        let unknown = [UInt8](repeating: 0x5A, count: 16)
        let unknownUUID = UUID(uuid: unknown.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
        #expect(try Self.errorBeforeKDF(Self.replacingField(data, id: 2, with: unknown)) == .unknownCipher(unknownUUID))
        // ChaCha20 is a KDBX 4 cipher (12-byte nonce); a 3.1 IV is always 16 bytes (§1.8).
        let chaCha = KDFParametersTests.uuidBytes("D6038A2B-8B6F-4CB5-A524-339A31DBB59A")
        #expect(try Self.errorBeforeKDF(Self.replacingField(data, id: 2, with: chaCha)) == .invalidEncryptionIV(length: 16))
    }

    @Test("KDBX 3.0 (minor 0) is refused with 'not supported yet', before the KDF")
    func minorZero() throws {
        var data = try Self.empty.data()
        data[8] = 0
        #expect(try Self.errorBeforeKDF(data) == .versionNotSupportedYet(FormatVersion(major: 3, minor: 0)))
    }

    @Test("Cancellation: before the KDF, during it, and in the block stream stage")
    func cancellation() throws {
        let data = try Self.password.data()
        #expect(try Self.errorBeforeKDF(data) == .cancelled)
        // The KDF stage alone, since the stages after it ask too. Yes at the third call: after the one before the KDF
        // and the one before its first 65 536 rounds (of millions).
        let calls = Atomic<Int>(0)
        let options = KDBXOpenOptions.tests(shouldCancel: { calls.add(1, ordering: .relaxed).newValue >= 3 })
        let key = try Self.password.key()
        #expect(throws: KDBXError.cancelled) {
            try KDBX3Payload.transformedKey(header: OuterHeader(bytes: data), key: key, options: options)
        }
        #expect(calls.load(ordering: .relaxed) == 3)
        #expect(try Self.error(data, options: KDBXOpenOptions.tests(shouldCancel: { true })) == .cancelled)
    }

}

/// Decrypted but malformed payloads, built with the password fixture's own key.
extension KDBX3FileTests {
    /// The password fixture's header followed by AES-256-CBC(`plaintext`) under its cipher key and IV.
    static func rebuilt(plaintext: [UInt8]) throws -> Data {
        let data = try password.data()
        let header = try OuterHeader(bytes: data)
        let cipherKey = KDBX4Keys(seed: header.masterSeed, transformedKey: try transformedKey(password)).cipherKey
        return data.prefix(header.byteRange.upperBound)
            + Data(try Backend.aes256CBCEncrypt(plaintext, key: cipherKey, iv: header.encryptionIV))
    }

    static func startBytes() throws -> [UInt8] {
        try #require(try OuterHeader(bytes: password.data()).legacy).streamStartBytes
    }

    @Test("The rebuilt file opens when its payload is valid (checks the builder used below)")
    func rebuiltOpens() throws {
        let xml = Array(utf8: "<KeePassFile/>")
        let stream = HashedBlockStreamTests.encode(try GZip.compress(xml), blockSize: 7)
        #expect(try Self.open(Self.rebuilt(plaintext: Self.startBytes() + stream)).get().bytes == xml)
    }

    @Test("Inside a decrypted payload: short plaintext, damaged block stream, bad GZip, bomb: typed errors")
    func malformedPayload() throws {
        let start = try Self.startBytes()
        #expect(try Self.error(Self.rebuilt(plaintext: Array(start.prefix(31)))) == .wrongKeyOrCorrupted)
        #expect(try Self.error(Self.rebuilt(plaintext: start)) == .hashedBlockStream(.missingFinalBlock(blockIndex: 0)))
        var stream = HashedBlockStreamTests.encode(try GZip.compress(Array(utf8: "<KeePassFile/>")), blockSize: 1 << 20)
        stream[10] ^= 0x01
        #expect(try Self.error(Self.rebuilt(plaintext: start + stream)) == .hashedBlockStream(.hashMismatch(blockIndex: 0)))
        let valid = HashedBlockStreamTests.encode(try GZip.compress(Array(utf8: "<KeePassFile/>")), blockSize: 1 << 20)
        #expect(try Self.error(Self.rebuilt(plaintext: start + valid + [0])) == .hashedBlockStream(.trailingBytes))
        let notGZip = HashedBlockStreamTests.encode(Array(utf8: "<KeePassFile/>"), blockSize: 1 << 20)
        #expect(try Self.error(Self.rebuilt(plaintext: start + notGZip)) == .decompression(.corrupted))
        let bomb = HashedBlockStreamTests.encode(try GZip.compress([UInt8](repeating: 0, count: 32 << 20)), blockSize: 1 << 20)
        let options = KDBXOpenOptions.tests(maximumDecompressedBytes: 1 << 20)
        #expect(try Self.error(Self.rebuilt(plaintext: start + bomb), options: options) == .decompression(.outputAboveCeiling(1 << 20)))
    }
}
