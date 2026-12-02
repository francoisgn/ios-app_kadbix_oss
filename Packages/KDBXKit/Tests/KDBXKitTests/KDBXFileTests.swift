// SPDX-License-Identifier: MPL-2.0
import Foundation
import Synchronization
import Testing
@testable import KDBXKit

/// From a KDBX 4 file and a composite key to the verified, decrypted, decompressed payload (docs/specs/README.md §1.2):
/// header SHA-256, header HMAC, HMAC block stream, AES-256-CBC or ChaCha20, GZip. Black box: the pykeepass fixtures
/// (Fixtures/pykeepass/MANIFEST.md); the password is read from Fixtures/vectors/composite-key.json.
@Suite("KDBX 4 payload")
struct KDBXFileTests {
    private typealias Backend = PlatformCrypto

    /// One pykeepass fixture and its key components (MANIFEST.md).
    struct Fixture: Sendable, CustomTestStringConvertible {
        let name: String
        let keyFile: String?
        var testDescription: String { name }

        func data() throws -> Data {
            try OuterHeaderFixtureTests.fixture("pykeepass/\(name)")
        }

        func key(password: String? = nil) throws -> CompositeKey {
            let keyFile = try keyFile.map { try CompositeKeyTests.keyFile("pykeepass/\($0)") }
            return try CompositeKey(password: password ?? CompositeKeyTests.password(), keyFile: keyFile)
        }
    }

    static let aesKDF = Fixture(name: "kdbx40-aeskdf-aes-nocompress", keyFile: nil)
    static let argon2dAES = Fixture(name: "kdbx40-argon2d-aes", keyFile: nil)
    static let argon2idChaCha = Fixture(name: "kdbx40-argon2id-chacha20", keyFile: nil)
    static let keyFileChaCha = Fixture(name: "kdbx40-argon2d-chacha20-keyfile", keyFile: "kdbx40-argon2d-chacha20-keyfile.key")
    static let all = [aesKDF, argon2dAES, argon2idChaCha, keyFileChaCha]

    static func open(_ data: Data, key: CompositeKey, options: KDBXOpenOptions = .init()) -> Result<DecryptedPayload, KDBXError> {
        do {
            return .success(try KDBXFile.decryptPayload(from: data, key: key, options: options))
        } catch {
            return .failure(error)
        }
    }

    static func error(_ data: Data, fixture: Fixture = aesKDF, options: KDBXOpenOptions = .init()) throws -> KDBXError? {
        guard case .failure(let error) = open(data, key: try fixture.key(), options: options) else { return nil }
        return error
    }

    /// The payload is the inner header (kdbx.html: `t ‖ Int32 s ‖ V` fields in any order, ending with field 0; field 1
    /// the inner stream ID, 4 bytes; field 3 a binary) followed by the XML document. A minimal walk, only to find
    /// where the XML starts: the inner-header reader is LOT-009.
    static func checkPayload(_ payload: [UInt8]) {
        var reader = ByteReader(payload)
        var fields: [UInt8: [UInt8]] = [:]
        while true {
            let id = reader.read(UInt8.self), size = reader.read(Int32.self)
            let value = reader.readBytes(Int(size ?? -1))
            guard let id, let value else {
                Issue.record("inner header cut")
                return
            }
            if id == 0 { break }
            fields[id] = value
        }
        #expect(fields[1]?.count == 4)
        // Field 3: a flags byte, then the attachment of MANIFEST.md.
        let attachment = fields[3].flatMap { String(bytes: $0.dropFirst(), encoding: .utf8) }
        #expect(attachment?.hasPrefix("Attachment payload: synthetic, 1 line.") == true)
        let xml = reader.readBytes(reader.remaining) ?? []
        let text = String(bytes: xml, encoding: .utf8) ?? ""
        #expect(text.hasPrefix("<?xml") || text.hasPrefix("<KeePassFile"))
        for expected in ["<KeePassFile", "Sample login", "KeePass TOTP fields", "Empty password entry", "Banking", "Nested"] {
            #expect(text.contains(expected), "XML lacks \(expected)")
        }
    }

    // MARK: - Fixtures open

    @Test("Every pykeepass fixture opens: AES-KDF (G2), Argon2d/id, AES-256, ChaCha20 (G7), raw key file (G3)",
          arguments: all)
    func fixtureOpens(fixture: Fixture) throws {
        let data = try fixture.data()
        let payload = try KDBXFile.decryptPayload(from: data, key: fixture.key())
        #expect(payload.header == (try OuterHeader(bytes: data)))
        Self.checkPayload(payload.bytes)
    }

    @Test("A Data slice that does not start at index 0 opens the same", arguments: all)
    func dataSlice(fixture: Fixture) throws {
        let data = try fixture.data()
        let slice = (Data(repeating: 0xEE, count: 5) + data + Data(repeating: 0xEE, count: 3)).dropFirst(5).dropLast(3)
        #expect(slice.startIndex == 5)
        let payload = try KDBXFile.decryptPayload(from: slice, key: fixture.key())
        #expect(payload.bytes == (try KDBXFile.decryptPayload(from: data, key: fixture.key())).bytes)
    }

    @Test("ChaCha20 outer cipher starts at block counter 0 (G7): counter 1 does not give the inner header")
    func chaCha20Counter() throws {
        let fixture = Self.argon2idChaCha
        let data = try fixture.data()
        let header = try OuterHeader(bytes: data)
        let keys = try KDBXFile.deriveKeys(header: header, key: fixture.key(), options: .init())
        let blocks = try HMACBlockStream.decode(data[(header.byteRange.upperBound + 64)...], keys: keys)
        for (counter, gzipMagic) in [(UInt32(0), true), (1, false)] {
            var plain = blocks
            try ChaCha20(key: keys.cipherKey, nonce: header.encryptionIV, counter: counter).xor(&plain)
            #expect((Array(plain.prefix(2)) == [0x1F, 0x8B]) == gzipMagic, "counter \(counter)")
        }
    }

    @Test("KeePassXC 3.1 fixtures are refused with the typed 'not supported yet' error, before any KDF", arguments: [
        "password", "password-and-keyfile", "keyfile-only", "empty"
    ])
    func kdbx31Refused(name: String) throws {
        let data = try OuterHeaderFixtureTests.fixture("keepassxc-2.7.6/\(name)")
        let started = ContinuousClock.now
        #expect(throws: KDBXError.versionNotSupportedYet(FormatVersion(major: 3, minor: 1))) {
            try KDBXFile.decryptPayload(from: data, key: CompositeKey(password: "", keyFile: nil))
        }
        // 4 to 6 million AES-KDF rounds would take seconds: the refusal comes first.
        #expect(ContinuousClock.now - started < .seconds(1))
    }

    // MARK: - Wrong key

    @Test("Wrong password, missing key file: wrongKeyOrCorrupted", arguments: all)
    func wrongKey(fixture: Fixture) throws {
        let data = try fixture.data()
        let wrongPassword = try fixture.key(password: CompositeKeyTests.password() + "!")
        #expect(throws: KDBXError.wrongKeyOrCorrupted) { try KDBXFile.decryptPayload(from: data, key: wrongPassword) }
        if fixture.keyFile != nil {
            let passwordOnly = try CompositeKey(password: CompositeKeyTests.password(), keyFile: nil)
            #expect(throws: KDBXError.wrongKeyOrCorrupted) { try KDBXFile.decryptPayload(from: data, key: passwordOnly) }
        }
    }

    // MARK: - Tampering

    static func flipped(_ data: Data, at offset: Int) -> Data {
        var copy = data
        copy[offset] ^= 0x01
        return copy
    }

    @Test("A flipped byte in the header (master seed), in its stored SHA-256, in its HMAC: each its typed error")
    func headerTampering() throws {
        let data = try Self.aesKDF.data()
        let header = try OuterHeader(bytes: data)
        let end = header.byteRange.upperBound
        let seedOffset = try #require(data.firstRange(of: Data(header.masterSeed))?.lowerBound)
        #expect(try Self.error(Self.flipped(data, at: seedOffset)) == .headerCorrupted)
        #expect(try Self.error(Self.flipped(data, at: end)) == .headerCorrupted)
        #expect(try Self.error(Self.flipped(data, at: end + 31)) == .headerCorrupted)
        #expect(try Self.error(Self.flipped(data, at: end + 32)) == .wrongKeyOrCorrupted)
        #expect(try Self.error(Self.flipped(data, at: end + 63)) == .wrongKeyOrCorrupted)
    }

    @Test("A flipped byte in a block HMAC, in ciphertext, in the final empty block: blockStream errors", arguments: [
        aesKDF, argon2idChaCha
    ])
    func blockTampering(fixture: Fixture) throws {
        let data = try fixture.data()
        let start = try OuterHeader(bytes: data).byteRange.upperBound + 64
        // Each fixture is one data block (< 1 MiB) and the final block, which is the file's last 36 bytes.
        let firstSize = Int(try #require(Int32(littleEndianBytes: Array(data[(start + 32)..<(start + 36)]))))
        #expect(start + 36 + firstSize + 36 == data.count)
        let failure = { (index: UInt64) in KDBXError.blockStream(.authenticationFailed(blockIndex: index)) }
        #expect(try Self.error(Self.flipped(data, at: start), fixture: fixture) == failure(0))
        #expect(try Self.error(Self.flipped(data, at: start + 36), fixture: fixture) == failure(0))
        #expect(try Self.error(Self.flipped(data, at: data.count - 37), fixture: fixture) == failure(0))
        #expect(try Self.error(Self.flipped(data, at: data.count - 36), fixture: fixture) == failure(1))
        #expect(try Self.error(Self.flipped(data, at: data.count - 5), fixture: fixture) == failure(1))
        var negative = data
        negative[start + 35] ^= 0x80
        #expect(try Self.error(negative, fixture: fixture) == .blockStream(.negativeBlockSize(blockIndex: 0)))
    }

    @Test("Every byte is authenticated: a flipped bit at any sampled offset, or any cut, fails with a typed error")
    func everyByteAuthenticated() throws {
        let data = try Self.aesKDF.data()
        let key = try Self.aesKDF.key()
        // Stride 7 over the whole file (more than a thousand opens, each a full open with the cheap AES-KDF).
        for offset in stride(from: 0, to: data.count, by: 7) {
            guard case .failure = Self.open(Self.flipped(data, at: offset), key: key) else {
                Issue.record("flipped byte at \(offset) opened")
                continue
            }
        }
        for length in stride(from: 0, to: data.count, by: 61) {
            guard case .failure = Self.open(data.prefix(length), key: key) else {
                Issue.record("file cut at \(length) opened")
                continue
            }
        }
    }

    // MARK: - Truncation and framing

    @Test("Truncated files: in the preamble, the header, its hash and HMAC, a block, before the final block")
    func truncated() throws {
        let data = try Self.aesKDF.data()
        let end = try OuterHeader(bytes: data).byteRange.upperBound
        let cut = { (length: Int) throws -> KDBXError? in try Self.error(data.prefix(length)) }
        #expect(try cut(0) == .header(.signature(.truncated)))
        #expect(try cut(11) == .header(.signature(.truncated)))
        #expect(try cut(20) == .header(.truncated))
        #expect(try cut(end) == .truncated)
        #expect(try cut(end + 63) == .truncated)
        #expect(try cut(end + 64) == .blockStream(.missingFinalBlock(blockIndex: 0)))
        #expect(try cut(end + 100) == .blockStream(.truncated(blockIndex: 0)))
        #expect(try cut(data.count - 36) == .blockStream(.missingFinalBlock(blockIndex: 1)))
        #expect(try cut(data.count - 1) == .blockStream(.truncated(blockIndex: 1)))
        #expect(try Self.error(data + [0]) == .blockStream(.trailingBytes))
    }

    // MARK: - Header semantics (hash recomputed, so that only the change under test is seen)

    /// `data` with `replacement` written at `offset` inside the header and the header SHA-256 recomputed.
    static func rewritingHeader(_ data: Data, at offset: Int, with replacement: [UInt8]) throws -> Data {
        var copy = data
        copy.replaceSubrange(offset..<(offset + replacement.count), with: replacement)
        let end = try OuterHeader(bytes: copy).byteRange.upperBound
        copy.replaceSubrange(end..<(end + 32), with: Backend.sha256(Array(copy[0..<end])))
        return copy
    }

    @Test("Unknown cipher UUID, and an IV whose length does not fit the cipher: typed errors")
    func cipherErrors() throws {
        let data = try Self.aesKDF.data()
        let header = try OuterHeader(bytes: data)
        let cipherBytes = withUnsafeBytes(of: header.cipherID.uuid) { Array($0) }
        let cipherOffset = try #require(data.firstRange(of: Data(cipherBytes))?.lowerBound)
        let unknown = [UInt8](repeating: 0x5A, count: 16)
        let unknownUUID = UUID(uuid: unknown.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
        #expect(try Self.error(Self.rewritingHeader(data, at: cipherOffset, with: unknown)) == .unknownCipher(unknownUUID))
        // ChaCha20 with this AES file's 16-byte IV (kdbx.html: 12 bytes for ChaCha20).
        let chaCha = KDFParametersTests.uuidBytes("D6038A2B-8B6F-4CB5-A524-339A31DBB59A")
        #expect(try Self.error(Self.rewritingHeader(data, at: cipherOffset, with: chaCha)) == .invalidEncryptionIV(length: 16))
    }

    @Test("Argon2 memory above the caller's ceiling is refused before deriving (K1)")
    func argon2Ceiling() throws {
        let options = KDBXOpenOptions(argon2MemoryCeilingBytes: 512 * 1024)
        #expect(try Self.error(Self.argon2dAES.data(), fixture: Self.argon2dAES, options: options)
            == .kdf(.argon2(.memoryAboveCeiling(requiredBytes: 1 << 20, ceilingBytes: 512 * 1024))))
    }

    @Test("Cancellation during the KDF: cancelled", arguments: [aesKDF, argon2dAES])
    func cancelled(fixture: Fixture) throws {
        let options = KDBXOpenOptions(shouldCancel: { true })
        #expect(try Self.error(fixture.data(), fixture: fixture, options: options) == .cancelled)
    }

    // MARK: - Authenticated but malformed payloads (built with the fixture's own keys)

    /// The argon2d-aes fixture's header, hash and HMAC, followed by a new block stream carrying `plaintext`,
    /// AES-256-CBC-encrypted with `padding`.
    static func rebuilt(plaintext: [UInt8], padding: CBCPadding = .pkcs7) throws -> Data {
        let fixture = argon2dAES
        let data = try fixture.data()
        let header = try OuterHeader(bytes: data)
        let keys = try KDBXFile.deriveKeys(header: header, key: fixture.key(), options: .init())
        let ciphertext = try Backend.aes256CBCEncrypt(plaintext, key: keys.cipherKey, iv: header.encryptionIV, padding: padding)
        return data.prefix(header.byteRange.upperBound + 64) + HMACBlockStream.encode(ciphertext, keys: keys)
    }

    @Test("The rebuilt file opens when its payload is valid (checks the builder used below)")
    func rebuiltOpens() throws {
        let inner = Array(utf8: "inner header and XML")
        let payload = try KDBXFile.decryptPayload(from: Self.rebuilt(plaintext: GZip.compress(inner)), key: Self.argon2dAES.key())
        #expect(payload.bytes == inner)
    }

    @Test("A compression bomb in an authenticated payload stops at the caller's ceiling")
    func bomb() throws {
        let bomb = try GZip.compress([UInt8](repeating: 0, count: 32 << 20))
        let data = try Self.rebuilt(plaintext: bomb)
        let options = KDBXOpenOptions(maximumDecompressedBytes: 1 << 20)
        #expect(try Self.error(data, fixture: Self.argon2dAES, options: options) == .decompression(.outputAboveCeiling(1 << 20)))
    }

    @Test("Authenticated payload with bad PKCS#7 padding or bad GZip: typed errors")
    func malformedPayload() throws {
        let badPadding = try Self.rebuilt(plaintext: [UInt8](repeating: 0, count: 32), padding: .none)
        #expect(try Self.error(badPadding, fixture: Self.argon2dAES) == .payloadCorrupted)
        let notGZip = try Self.rebuilt(plaintext: Array(utf8: "<KeePassFile/>"))
        #expect(try Self.error(notGZip, fixture: Self.argon2dAES) == .decompression(.corrupted))
    }
}

/// Cancellation points of the open (`KDBXOpenOptions.shouldCancel`).
extension KDBXFileTests {
    @Test("Cancellation is honoured at every check point: cancelling at call n gives cancelled until the open completes",
          arguments: [aesKDF, argon2idChaCha])
    func cancellationPoints(fixture: Fixture) throws {
        let data = try fixture.data()
        let key = try fixture.key()
        var cancelledOpens = 0
        for limit in 1...10_000 {
            let calls = Atomic<Int>(0)
            let options = KDBXOpenOptions(shouldCancel: { calls.add(1, ordering: .relaxed).newValue >= limit })
            switch Self.open(data, key: key, options: options) {
            case .success(let payload):
                Self.checkPayload(payload.bytes)
                // KDF (before and during), each block, then before inflate or after decryption: several points.
                #expect(cancelledOpens >= 4, "only \(cancelledOpens) cancellation points")
                return
            case .failure(let error):
                #expect(error == .cancelled, "call \(limit): \(error)")
                cancelledOpens += 1
            }
        }
        Issue.record("never completed")
    }

    @Test("Cancellation after the KDF: the block stream and GZip stages stop with cancelled")
    func cancellationAfterKDF() throws {
        let fixture = Self.argon2dAES
        let data = try fixture.data()
        let header = try OuterHeader(bytes: data)
        let keys = try KDBXFile.deriveKeys(header: header, key: fixture.key(), options: .init())
        #expect(throws: KDBXError.cancelled) {
            try KDBXFile.decryptPayload(from: data, header: header, keys: keys, options: KDBXOpenOptions(shouldCancel: { true }))
        }
    }
}
