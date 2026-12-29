// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Twofish with a 256-bit key, from B. Schneier et al., "Twofish: A 128-Bit Block Cipher" (15 June 1998), and the
/// authors' known-answer and Monte Carlo values (schneier.com twofish-kat.zip, KEYSIZE=256 sections).
///
/// The vectors are read from `Fixtures/vectors/twofish.json` (built by `generate-twofish.py`, whose header record
/// gives the download URL and its SHA-256). Only the diskette's data files were read, never an implementation.
@Suite("Twofish")
struct TwofishTests {
    static func vectors(group: String) -> [TestVector] {
        TestVectors.load("twofish").filter { $0.string("group") == group }
    }

    /// Guards against a vector file that is missing or lost entries (the loader then returns fewer vectors).
    @Test("All Twofish vectors are present")
    func vectorCount() {
        #expect(Self.vectors(group: "ecb-tbl").count == 49)
        #expect(Self.vectors(group: "ecb-vk").count == 256)
        #expect(Self.vectors(group: "ecb-vt").count == 128)
        #expect(Self.vectors(group: "ecb-ival").count == 1)
        #expect(Self.vectors(group: "cbc-encrypt-mct").count == 3)
        #expect(Self.vectors(group: "cbc-decrypt-mct").count == 3)
    }

    // MARK: Key schedule (paper §4.3)

    /// ECB_IVAL.TXT prints the S-box key words S0…S3 (§4.3, RS code) and the 40 expanded key words K0…K39 (§4.3.4).
    @Test("Key schedule matches the intermediate values of ECB_IVAL.TXT")
    func keySchedule() throws {
        let vector = try #require(Self.vectors(group: "ecb-ival").first)
        let schedule = try Twofish.KeySchedule(key: vector.hex("key"))
        #expect(schedule.sboxKey == Self.words(vector.string("sboxKeyWords")))
        #expect(schedule.subkeys == Self.words(vector.string("subkeyWords")))
        #expect(schedule.subkeys.count == 40)
    }

    // MARK: Block cipher (paper §4)

    @Test("Encryption matches the known-answer files", arguments: ["ecb-ival", "ecb-tbl", "ecb-vk", "ecb-vt"])
    func encrypt(group: String) throws {
        let vectors = Self.vectors(group: group)
        try #require(!vectors.isEmpty)
        for vector in vectors {
            let cipher = try Twofish(key: vector.hex("key"))
            var block = vector.hex("pt")
            try cipher.encryptBlocks(&block)
            #expect(block == vector.hex("ct"), "\(vector.string("id"))")
        }
    }

    @Test("Decryption matches the known-answer files", arguments: ["ecb-ival", "ecb-tbl", "ecb-vk", "ecb-vt"])
    func decrypt(group: String) throws {
        let vectors = Self.vectors(group: group)
        try #require(!vectors.isEmpty)
        for vector in vectors {
            let cipher = try Twofish(key: vector.hex("key"))
            var block = vector.hex("ct")
            try cipher.decryptBlocks(&block)
            #expect(block == vector.hex("pt"), "\(vector.string("id"))")
        }
    }

    // MARK: CBC (NIST SP 800-38A §6.2) through the Monte Carlo tests

    /// NIST AES candidate KAT/MCT description §4.4, one outer iteration: 10 000 single-block CBC decryptions, each
    /// ciphertext being the previous plaintext and each IV the previous ciphertext; then the KEY, IV and CT of the
    /// next record follow from the last two plaintexts (256-bit key: KEY xor (PT9998 ‖ PT9999)).
    @Test("CBC decryption matches the CBC_D_M.TXT Monte Carlo values")
    func cbcDecryptMonteCarlo() throws {
        let vectors = Self.vectors(group: "cbc-decrypt-mct")
        try #require(vectors.count == 3)
        for (index, vector) in vectors.enumerated() {
            let key = vector.hex("key"), cipher = try Twofish(key: key)
            var chaining = vector.hex("iv"), ciphertext = vector.hex("ct")
            var plaintexts: [[UInt8]] = [[], []]
            for _ in 0..<10_000 {
                let plaintext = try cipher.cbcDecrypt(ciphertext, iv: chaining, padding: .none)
                chaining = ciphertext
                ciphertext = plaintext
                plaintexts = [plaintexts[1], plaintext]
            }
            #expect(plaintexts[1] == vector.hex("pt"), "\(vector.string("id"))")
            if index + 1 < vectors.count {
                let next = vectors[index + 1]
                #expect(zip(key, plaintexts[0] + plaintexts[1]).map { $0 ^ $1 } == next.hex("key"))
                #expect(chaining == next.hex("iv"))
                #expect(plaintexts[1] == next.hex("ct"))
            }
        }
    }

    /// §4.3, the encrypt counterpart; encryption is internal and serves the tests (Kadbix only reads Twofish, G14).
    @Test("CBC encryption matches the CBC_E_M.TXT Monte Carlo values")
    func cbcEncryptMonteCarlo() throws {
        let vectors = Self.vectors(group: "cbc-encrypt-mct")
        try #require(vectors.count == 3)
        for (index, vector) in vectors.enumerated() {
            let key = vector.hex("key"), cipher = try Twofish(key: key), initialChaining = vector.hex("iv")
            var chaining = initialChaining, plaintext = vector.hex("pt")
            var ciphertexts: [[UInt8]] = [[], []]
            for step in 0..<10_000 {
                let ciphertext = try cipher.cbcEncrypt(plaintext, iv: chaining, padding: .none)
                plaintext = step == 0 ? initialChaining : ciphertexts[1]
                chaining = ciphertext
                ciphertexts = [ciphertexts[1], ciphertext]
            }
            #expect(ciphertexts[1] == vector.hex("ct"), "\(vector.string("id"))")
            if index + 1 < vectors.count {
                let next = vectors[index + 1]
                #expect(zip(key, ciphertexts[0] + ciphertexts[1]).map { $0 ^ $1 } == next.hex("key"))
                #expect(ciphertexts[1] == next.hex("iv"))
                #expect(ciphertexts[0] == next.hex("pt"))
            }
        }
    }

    /// SP 800-38A §6.2 over several blocks: P1 = D(C1) ⊕ IV, Pj = D(Cj) ⊕ Cj-1, checked against the block cipher.
    @Test("CBC decryption chains the blocks as SP 800-38A §6.2 defines")
    func cbcChaining() throws {
        var generator = SplitMix64(seed: 19)
        let key = (0..<32).map { _ in UInt8.random(in: 0...255, using: &generator) }
        let iv = (0..<16).map { _ in UInt8.random(in: 0...255, using: &generator) }
        let ciphertext = (0..<64).map { _ in UInt8.random(in: 0...255, using: &generator) }
        var expected = ciphertext
        try Twofish(key: key).decryptBlocks(&expected)
        for index in expected.indices {
            expected[index] ^= index < 16 ? iv[index] : ciphertext[index - 16]
        }
        #expect(try Twofish(key: key).cbcDecrypt(ciphertext, iv: iv, padding: .none) == expected)
    }

    @Test("PKCS#7: padding adds 1 to 16 bytes and round-trips", arguments: [0, 1, 15, 16, 17, 64])
    func pkcs7RoundTrip(length: Int) throws {
        let cipher = try Twofish(key: [UInt8](repeating: 0x2F, count: 32)), iv = [UInt8](repeating: 0x5C, count: 16)
        let message = [UInt8]((0..<length).map { UInt8(truncatingIfNeeded: $0) })
        let ciphertext = try cipher.cbcEncrypt(message, iv: iv)
        #expect(ciphertext.count == (length / 16 + 1) * 16)
        let raw = try cipher.cbcDecrypt(ciphertext, iv: iv, padding: .none)
        let padByte = UInt8(16 - length % 16)
        #expect(Array(raw.suffix(Int(padByte))) == [UInt8](repeating: padByte, count: Int(padByte)))
        #expect(try cipher.cbcDecrypt(ciphertext, iv: iv) == message)
    }

    @Test("PKCS#7: a bad padding is refused", arguments: [
        "000102030405060708090a0b0c0d0e00", // pad length 0
        "000102030405060708090a0b0c0d0e11", // pad length 17 > block
        "000102030405060708090a0b0c0d0503", // last 3 bytes must all be 03
        "0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f10" // 16 bytes of 0x10 expected, one is 0x0f
    ])
    func pkcs7BadPadding(lastBlock: String) throws {
        let cipher = try Twofish(key: [UInt8](repeating: 0x2F, count: 32)), iv = [UInt8](repeating: 0x5C, count: 16)
        let ciphertext = try cipher.cbcEncrypt([UInt8](hex: lastBlock), iv: iv, padding: .none)
        #expect(throws: CryptoError.invalidPadding) { try cipher.cbcDecrypt(ciphertext, iv: iv) }
    }

    // MARK: Refused inputs

    /// The paper defines 128, 192 and 256-bit keys (§4.3); KDBX derives a 32-byte key (SHA-256), so only 32 is taken.
    @Test("Key other than 32 bytes is refused", arguments: [0, 16, 24, 31, 33])
    func keyLength(length: Int) {
        #expect(throws: CryptoError.invalidKeyLength) { try Twofish(key: [UInt8](repeating: 1, count: length)) }
    }

    @Test("CBC refuses a wrong IV or ciphertext length")
    func cbcInvalidSizes() throws {
        let cipher = try Twofish(key: [UInt8](repeating: 1, count: 32)), iv = [UInt8](repeating: 2, count: 16)
        #expect(throws: CryptoError.invalidIVLength) {
            try cipher.cbcDecrypt([UInt8](repeating: 0, count: 16), iv: Array(iv.prefix(12)))
        }
        #expect(throws: CryptoError.invalidIVLength) { try cipher.cbcEncrypt([1], iv: iv + [0]) }
        #expect(throws: CryptoError.invalidDataLength) {
            try cipher.cbcDecrypt([UInt8](repeating: 0, count: 31), iv: iv)
        }
        #expect(throws: CryptoError.invalidDataLength) { try cipher.cbcDecrypt([], iv: iv) }
        #expect(try cipher.cbcDecrypt([], iv: iv, padding: .none).isEmpty)
        #expect(throws: CryptoError.invalidDataLength) { try cipher.cbcEncrypt([1, 2, 3], iv: iv, padding: .none) }
        var partial = [UInt8](repeating: 0, count: 17)
        #expect(throws: CryptoError.invalidDataLength) { try cipher.decryptBlocks(&partial) }
        #expect(partial == [UInt8](repeating: 0, count: 17))
    }

    // MARK: Key material

    /// AGENTS.md §3.8: the subkeys and the key-dependent S-box tables are key material; `wipe()`, which deinit runs,
    /// overwrites them all.
    @Test("wipe() zeroes the subkeys and the key-dependent tables")
    func wipe() throws {
        let cipher = try Twofish(key: [UInt8](repeating: 0xA5, count: 32))
        #expect(cipher.keyMaterialWords.contains { $0 != 0 })
        cipher.wipe()
        #expect(cipher.keyMaterialWords.allSatisfy { $0 == 0 })
    }

    static func words(_ text: String) -> [UInt32] {
        text.split(separator: " ").compactMap { UInt32($0, radix: 16) }
    }
}

/// A Twofish KDBX 4 file written by KeePassXC 2.7.6 (Fixtures/pykeepass/MANIFEST.md): the cipher UUID of KDBX-NOTES
/// G14, observed black-box, and a payload this implementation did not encrypt. The block stream is walked here only
/// to reach the ciphertext (docs/specs/README.md §1.2); the reader proper is LOT-008's.
@Suite("Twofish fixture (KeePassXC 2.7.6)")
struct TwofishFixtureTests {
    private typealias Backend = PlatformCrypto

    /// G14: no published specification names it; KeePassXC 2.7.6 shows "Twofish 256-bit" for this UUID and refuses
    /// the same file with its last byte changed ("Unsupported cipher").
    static let twofishCipherID = UUID(uuidString: "AD68F29F-576F-4BB9-A36A-D47AF965346C")

    @Test("kdbx40-aeskdf-twofish-nocompress.kdbx decrypts: HMACs check, CBC and PKCS#7 give the inner header and XML")
    func keePassXCWritten() throws {
        let bytes = [UInt8](try OuterHeaderFixtureTests.fixture("pykeepass/kdbx40-aeskdf-twofish-nocompress"))
        let header = try OuterHeader(bytes: bytes)
        #expect(header.version == FormatVersion(major: 4, minor: 0))
        #expect(header.cipherID == Self.twofishCipherID)
        #expect(header.compression == .none)
        #expect(header.encryptionIV.count == Twofish.blockLength)

        // §1.2 key computation, AES-KDF (KDF UUID C9D9F39A…, G2).
        let parameters = try #require(header.kdfParameters)
        guard case .bytes(let seed)? = parameters["S"], case .uint64(let rounds)? = parameters["R"] else {
            Issue.record("AES-KDF parameters S and R expected")
            return
        }
        let composite = try CompositeKey(password: CompositeKeyTests.password(), keyFile: nil)
        let transformed = try Backend.aesKDF(key: composite.rawKey, seed: seed, rounds: rounds, shouldCancel: { false })
        let cipherKey = Backend.sha256(header.masterSeed + transformed)
        let hmacBase = Backend.sha512(header.masterSeed + transformed + [1])
        func blockKey(_ index: UInt64) -> [UInt8] {
            var indexBytes: [UInt8] = []
            indexBytes.appendLittleEndian(index)
            return Backend.sha512(indexBytes + hmacBase)
        }

        // Header hash and HMAC (block index 2^64 - 1): the key derivation is right before any Twofish is involved.
        let headerBytes = Array(bytes[header.byteRange])
        var reader = ByteReader(bytes[header.byteRange.upperBound...])
        let headerHash = reader.readBytes(32), headerMAC = reader.readBytes(32)
        #expect(headerHash == Backend.sha256(headerBytes))
        #expect(headerMAC == Backend.hmacSHA256(key: blockKey(.max), message: headerBytes))

        // HMAC block stream: HMAC-SHA-256(i ‖ s ‖ M) ‖ s ‖ M, ending with an empty block.
        // Test-only; replaced by LOT-008's payload decryption.
        var ciphertext: [UInt8] = []
        for index in UInt64(0)... {
            guard let mac = reader.readBytes(32), let size = reader.read(Int32.self), size >= 0,
                  let block = reader.readBytes(Int(size)) else {
                Issue.record("truncated block \(index)")
                return
            }
            var message: [UInt8] = []
            message.appendLittleEndian(index)
            message.appendLittleEndian(size)
            #expect(mac == Backend.hmacSHA256(key: blockKey(index), message: message + block), "block \(index)")
            if size == 0 { break }
            ciphertext += block
        }

        let plaintext = try Twofish(key: cipherKey).cbcDecrypt(ciphertext, iv: header.encryptionIV)
        #expect(Array(plaintext.prefix(5)) == [1, 4, 0, 0, 0]) // inner header field 1 (stream cipher), 4 bytes
        let text = try #require(Self.xmlAfterInnerHeader(plaintext))
        #expect(text.contains("<KeePassFile>"))
        #expect(text.contains("Added by keepassxc-cli"))
        #expect(text.hasSuffix("</KeePassFile>") || text.hasSuffix("</KeePassFile>\n"))
    }

    /// Skips the inner header (§1.2: `t ‖ s ‖ V` fields up to the end field 0) and returns the XML that follows.
    static func xmlAfterInnerHeader(_ plaintext: [UInt8]) -> String? {
        var reader = ByteReader(plaintext)
        var fieldID: UInt8 = 0xFF
        while fieldID != 0 {
            guard let id = reader.read(UInt8.self), let size = reader.read(Int32.self), size >= 0,
                  reader.readBytes(Int(size)) != nil else { return nil }
            fieldID = id
        }
        return String(bytes: plaintext[reader.offset...], encoding: .utf8)
    }
}

/// Throughput of Twofish-CBC decryption over 1 MiB. Opt-in: `KDBXKIT_BENCHMARK=1 swift test -c release
/// -Xswiftc -enable-testing --filter Benchmark` (docs/PERFORMANCE.md); a debug build measures nothing useful.
@Suite("Benchmark: Twofish", .enabled(if: ProcessInfo.processInfo.environment["KDBXKIT_BENCHMARK"] != nil))
struct TwofishBenchmark {
    @Test("CBC decryption MB/s over 1 MiB")
    func throughput() throws {
        let size = 1 << 20
        let cipher = try Twofish(key: [UInt8](repeating: 0x11, count: 32)), iv = [UInt8](repeating: 0x22, count: 16)
        let ciphertext = [UInt8]((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        var best = Duration.seconds(1_000)
        for _ in 0..<10 {
            let elapsed = try ContinuousClock().measure {
                _ = try cipher.cbcDecrypt(ciphertext, iv: iv, padding: .none)
            }
            best = min(best, elapsed)
        }
        let seconds = Double(best.components.seconds) + Double(best.components.attoseconds) / 1e18
        let megabytesPerSecond = Double(size) / 1_000_000 / seconds
        print("BENCHMARK Twofish-CBC decrypt: \(String(format: "%.1f", megabytesPerSecond)) MB/s (1 MiB, best of 10)")
        #expect(megabytesPerSecond > 0)
    }
}
