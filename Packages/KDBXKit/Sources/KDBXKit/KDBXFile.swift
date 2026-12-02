// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Why a KDBX file cannot be opened.
///
/// A wrong key and a tampered header are one case (`wrongKeyOrCorrupted`): the header HMAC cannot tell them apart.
/// Once that HMAC matches, the key is right, so later failures are damage to the file, never a wrong key. KDBX 3.1 has
/// no HMAC: there the key is proven by the stream start bytes after decryption (KDBX-NOTES G1).
public enum KDBXError: Error, Equatable, Sendable {
    /// The outer header is unreadable (preamble, fields, KDF dictionary).
    case header(OuterHeaderError)
    /// A version this library will read but does not yet: KDBX 3 minors other than 1 (no source or sample, G1).
    case versionNotSupportedYet(FormatVersion)
    /// KDBX 4: the file ends before the header's SHA-256 and HMAC. KDBX 3.1: the ciphertext after the header is empty
    /// or not whole 16-byte blocks (cut, or bytes added).
    case truncated
    /// The stored SHA-256 of the header does not match: the file is damaged (no key involved).
    case headerCorrupted
    /// The header HMAC does not match: the key is wrong, or the header was altered. KDBX 3.1: the padding or the
    /// stream start bytes do not match after decryption, for the same two reasons.
    case wrongKeyOrCorrupted
    /// The outer cipher UUID (field 2) is neither AES-256 nor ChaCha20.
    case unknownCipher(UUID)
    /// The encryption IV (field 7) does not have the cipher's length: 16 bytes for AES-256, 12 for ChaCha20.
    case invalidEncryptionIV(length: Int)
    /// The KDF parameters are unusable or above the caller's limits.
    case kdf(KDFError)
    /// The caller asked to stop.
    case cancelled
    /// The block stream is damaged, cut or altered.
    case blockStream(HMACBlockStreamError)
    /// KDBX 3.1: the hashed block stream is damaged, cut or altered (the key was already proven).
    case hashedBlockStream(HashedBlockStreamError)
    /// The authenticated ciphertext does not decrypt (bad padding): the file was written wrongly.
    case payloadCorrupted
    /// The GZip payload is damaged or larger than the caller's ceiling.
    case decompression(GZipError)
    /// The platform crypto library failed on valid input.
    case backendFailure
    /// KDBX 4: the inner header at the start of the payload is unreadable (the key was proven: damage).
    case innerHeader(InnerHeaderError)
    /// The inner random stream cannot be set up (unsupported stream ID, KDBX-NOTES G19).
    case innerStream(InnerRandomStreamError)
    /// The XML document is refused (malformed, hostile, or not the KeePass schema), with the element path.
    case xml(DatabaseXMLError)
    /// KDBX 3.1: `Meta/HeaderHash` does not match the SHA-256 of the outer header: the unkeyed header fields were
    /// altered (lesson K8).
    case headerHashMismatch
}

/// Limits and cancellation for opening a file.
///
/// The defaults (2 GiB − 1 for the Argon2 matrix and for the GZip output; AES-KDF rounds never bounded) refuse nothing
/// KeePass may write (lesson K9): they are for files the caller trusts, such as tests and tools. The app and the AutoFill
/// extension must pass the memory they can really afford and a `shouldCancel` wired to the user or to a deadline
/// (lesson K1: an AutoFill extension is killed above its memory limit). Before the key is checked, a file can cost
/// whatever these limits allow: the header SHA-256 is unkeyed, so anyone can write a valid header with a huge KDF
/// cost; that denial of service is accepted under K9 (KDBX-NOTES G18) and bounded only by these options.
public struct KDBXOpenOptions: Sendable {
    /// Largest Argon2 memory matrix to allocate, in bytes (default: the KDBX maximum, 2 GiB - 1).
    public var argon2MemoryCeilingBytes: UInt64
    /// Largest GZip output to produce, in bytes (default: 2 GiB - 1): protection against compression bombs.
    public var maximumDecompressedBytes: Int
    /// Asked during the KDF, before each block, before decompressing, for each GZip chunk and every 4 096 XML
    /// elements; returning true stops the open with `KDBXError.cancelled`. Synchronous API: an async caller passes
    /// `{ Task.isCancelled }`.
    public var shouldCancel: @Sendable () -> Bool
    /// Deepest XML element nesting accepted (default 256, the nesting libxml2 itself accepts without its "huge"
    /// option): above it, `DatabaseXMLError.depthLimitExceeded`. Groups nest one level each.
    public var maximumXMLDepth: Int
    /// Most XML elements accepted; nil (default): the decompressed XML length / 6 + 4 096. Every element of the KeePass
    /// schema takes at least 6 bytes (`<Key/>`, the shortest name), so no document KeePass or KeePassXC writes reaches
    /// it (lesson K9); elements outside the schema are bounded by `maximumUnknownXMLItems` first. Above it,
    /// `DatabaseXMLError.elementLimitExceeded`.
    public var maximumXMLElements: Int?
    /// Longest text of one XML element, in UTF-8 bytes; nil (default): the decompressed XML length. Above it,
    /// `DatabaseXMLError.textLimitExceeded`.
    public var maximumXMLTextBytes: Int?
    /// Most unknown items kept for the writer (KDBX-NOTES G4): elements outside the model and attributes the model
    /// does not read; nil (default): 10 000 + the XML length / 32 (the smallest entry, `<Entry><UUID>…</UUID></Entry>`,
    /// takes 49 bytes, so even one unknown element per entry fits; KDBX-NOTES G20). Each kept item costs about 100
    /// bytes against a few bytes of XML, so this bounds the memory a small (GZip-compressed) file can make the reader
    /// hold (lesson K1);
    /// KeePass and KeePassXC write none outside the schema. Above it, `DatabaseXMLError.unknownContentLimitExceeded`.
    public var maximumUnknownXMLItems: Int?
    /// Most bytes of names, attribute values and text kept as unknown content; nil (default): 1 MiB + half the XML
    /// length. Above it, `DatabaseXMLError.unknownContentLimitExceeded`.
    public var maximumUnknownXMLBytes: Int?

    /// Options; see each property.
    public init(
        argon2MemoryCeilingBytes: UInt64 = Argon2Parameters.maximumMemoryBytes,
        maximumDecompressedBytes: Int = Int(Int32.max),
        maximumXMLDepth: Int = 256,
        maximumXMLElements: Int? = nil,
        maximumXMLTextBytes: Int? = nil,
        maximumUnknownXMLItems: Int? = nil,
        maximumUnknownXMLBytes: Int? = nil,
        shouldCancel: @escaping @Sendable () -> Bool = { false }
    ) {
        self.argon2MemoryCeilingBytes = argon2MemoryCeilingBytes
        self.maximumDecompressedBytes = maximumDecompressedBytes
        self.maximumXMLDepth = maximumXMLDepth
        self.maximumXMLElements = maximumXMLElements
        self.maximumXMLTextBytes = maximumXMLTextBytes
        self.maximumUnknownXMLItems = maximumUnknownXMLItems
        self.maximumUnknownXMLBytes = maximumUnknownXMLBytes
        self.shouldCancel = shouldCancel
    }
}

/// A KDBX file's verified, decrypted and decompressed payload, and its outer header.
///
/// The payload is secret (the inner stream key, every unprotected field): it is held in wipeable storage, zeroed when
/// the last copy of this value goes (AGENTS.md §3.8, AUDIT-KeeForge F-L1). Best effort, as for `SecretBytes`.
public struct DecryptedPayload: Sendable {
    /// The parsed outer header.
    public let header: OuterHeader
    /// SHA-256 of the outer header bytes, first signature byte through the end-of-header field. Verified for KDBX 4
    /// (the stored SHA-256 after the header); for KDBX 3.1, `Database(payload:)` compares it with `Meta/HeaderHash`
    /// when present (lesson K8, derived G1.6, KDBX-NOTES G1).
    public let headerHash: [UInt8]
    private let storage: SecretBytes

    init(header: OuterHeader, headerHash: [UInt8], bytes: consuming [UInt8]) {
        self.header = header
        self.headerHash = headerHash
        self.storage = SecretBytes(bytes)
    }

    /// KDBX 4: the inner header followed by the XML document (kdbx.html); KDBX 3.1: the XML document only (§1.8). For
    /// the inner-header and XML readers (LOT-009, LOT-010). Read it without keeping a copy: a copy alive when this
    /// value goes is not wiped.
    public var bytes: [UInt8] { storage.bytes }
}

/// Opening a KDBX file (docs/specs/README.md §1.2, https://keepass.info/help/kb/kdbx.html).
public enum KDBXFile {
    /// Outer cipher UUIDs (§1.2): AES-256-CBC with PKCS#7 (FIPS 197) and ChaCha20 (RFC 8439).
    static let aes256 = UUID(uuid: (0x31, 0xC1, 0xF2, 0xE6, 0xBF, 0x71, 0x43, 0x50, 0xBE, 0x58, 0x05, 0x21, 0x6A, 0xFC, 0x5A, 0xFF))
    static let chaCha20 = UUID(uuid: (0xD6, 0x03, 0x8A, 0x2B, 0x8B, 0x6F, 0x4C, 0xB5, 0xA5, 0x24, 0x33, 0x9A, 0x31, 0xDB, 0xB5, 0x9A))
    /// Bytes of the header's SHA-256 and of its HMAC-SHA-256, which follow the header.
    static let headerAuthenticationLength = 64

    /// Verifies and decrypts a KDBX 4 or KDBX 3.1 file with `key`.
    ///
    /// KDBX 4 order (cheap checks before the KDF, nothing decrypted before it is authenticated): parse the outer
    /// header; check the header's SHA-256; check the cipher, IV and KDF parameters; run the KDF; check the header HMAC
    /// in constant time; authenticate every block, then decrypt and decompress. KDBX 3.1: `KDBX3Payload`.
    public static func decryptPayload(
        from data: Data, key: CompositeKey, options: KDBXOpenOptions = .init()
    ) throws(KDBXError) -> DecryptedPayload {
        // Offsets below are from the first byte: a slice of a larger `Data` is rebased first.
        let data = data.startIndex == 0 ? data : Data(data)
        let header: OuterHeader
        do {
            header = try OuterHeader(bytes: data)
        } catch {
            throw .header(error)
        }
        if header.version.major == 3 { return try KDBX3Payload.decryptPayload(from: data, header: header, key: key, options: options) }
        let headerBytes = data[header.byteRange]
        let authenticationEnd = header.byteRange.upperBound + headerAuthenticationLength
        guard data.count >= authenticationEnd else { throw .truncated }
        let storedHash = Array(data[header.byteRange.upperBound..<(header.byteRange.upperBound + 32)])
        let storedHMAC = Array(data[(header.byteRange.upperBound + 32)..<authenticationEnd])
        let headerHash = PlatformCrypto.sha256(Array(headerBytes))
        // kdbx.html: the SHA-256 detects corruption; it is not secret, but compared like every MAC anyway.
        guard PlatformCrypto.constantTimeEqual(headerHash, storedHash) else {
            throw .headerCorrupted
        }
        try checkCipher(header)
        let keys = try deriveKeys(header: header, key: key, options: options)
        var headerKey = keys.headerHMACKey()
        defer { PlatformCrypto.zeroize(&headerKey) }
        let headerHMAC = PlatformCrypto.hmacSHA256(key: headerKey, message: Array(headerBytes))
        guard PlatformCrypto.constantTimeEqual(headerHMAC, storedHMAC) else { throw .wrongKeyOrCorrupted }
        let payload = try decryptPayload(from: data, header: header, keys: keys, options: options)
        return DecryptedPayload(header: header, headerHash: headerHash, bytes: payload)
    }

    /// The cipher is known and the IV has its length (§1.2: 16 bytes for AES, 12 for ChaCha20).
    static func checkCipher(_ header: OuterHeader) throws(KDBXError) {
        let ivLength: Int
        switch header.cipherID {
        case aes256: ivLength = PlatformCrypto.aesBlockLength
        case chaCha20: ivLength = ChaCha20Core.nonceLength
        default: throw .unknownCipher(header.cipherID)
        }
        guard header.encryptionIV.count == ivLength else { throw .invalidEncryptionIV(length: header.encryptionIV.count) }
    }

    /// Reads the KDF parameters, runs the KDF on the composite key and derives the keys (§1.2 "Key computation").
    static func deriveKeys(header: OuterHeader, key: CompositeKey, options: KDBXOpenOptions) throws(KDBXError) -> KDBX4Keys {
        // OuterHeader requires field 11 for KDBX 4; the nil case is a 3.1 header, refused before.
        guard let dictionary = header.kdfParameters else { throw .header(.missingField(OuterHeader.FieldID.kdfParameters.rawValue)) }
        let parameters: KDFParameters
        do {
            parameters = try KDFParameters(dictionary: dictionary, argon2MemoryCeilingBytes: options.argon2MemoryCeilingBytes)
        } catch {
            throw .kdf(error)
        }
        var transformed = try transformedKey(key, parameters: parameters, options: options)
        defer { PlatformCrypto.zeroize(&transformed) }
        return KDBX4Keys(seed: header.masterSeed, transformedKey: transformed)
    }

    /// T = KDF(R) for validated parameters; shared by KDBX 4 (field 11) and KDBX 3.1 (AES-KDF from fields 5 and 6).
    /// `shouldCancel` is asked once before the KDF and then during it. The caller wipes T.
    static func transformedKey(
        _ key: CompositeKey, parameters: KDFParameters, options: KDBXOpenOptions
    ) throws(KDBXError) -> [UInt8] {
        var compositeKey = key.rawKey
        defer { PlatformCrypto.zeroize(&compositeKey) }
        if options.shouldCancel() { throw .cancelled }
        do {
            return try parameters.transform(compositeKey, shouldCancel: options.shouldCancel)
        } catch .cancelled {
            throw .cancelled
        } catch {
            throw .kdf(error)
        }
    }

    /// The stages after the header HMAC: authenticate every block, decrypt, decompress (§1.2). `shouldCancel` is asked
    /// before each block, before decompressing and before each 64 KiB of GZip output.
    static func decryptPayload(
        from data: Data, header: OuterHeader, keys: KDBX4Keys, options: KDBXOpenOptions
    ) throws(KDBXError) -> [UInt8] {
        let streamStart = header.byteRange.upperBound + headerAuthenticationLength
        var plaintext: [UInt8]
        do {
            plaintext = try HMACBlockStream.decode(data[streamStart...], keys: keys, shouldCancel: options.shouldCancel)
        } catch .cancelled {
            throw .cancelled
        } catch {
            throw .blockStream(error)
        }
        try decrypt(&plaintext, header: header, keys: keys)
        return try decompress(plaintext, header: header, options: options)
    }

    /// The payload as field 3 says (§1.2, same flag in 3.1): as is, or GZip-inflated under the caller's ceiling, the
    /// compressed bytes wiped. `shouldCancel` is asked before inflating and before each 64 KiB of output.
    static func decompress(
        _ plaintext: consuming [UInt8], header: OuterHeader, options: KDBXOpenOptions
    ) throws(KDBXError) -> [UInt8] {
        switch header.compression {
        case .none:
            return plaintext
        case .gzip:
            defer { PlatformCrypto.zeroize(&plaintext) }
            if options.shouldCancel() { throw .cancelled }
            do {
                return try GZip.decompress(
                    plaintext, maximumOutputBytes: options.maximumDecompressedBytes, shouldCancel: options.shouldCancel)
            } catch .cancelled {
                throw .cancelled
            } catch {
                throw .decompression(error)
            }
        }
    }

    /// Decrypts the authenticated ciphertext in place: AES-256-CBC with PKCS#7, or ChaCha20 with the 12-byte IV as
    /// nonce and initial block counter 0 (KDBX-NOTES G7, confirmed on the pykeepass fixtures by LOT-008).
    static func decrypt(_ data: inout [UInt8], header: OuterHeader, keys: KDBX4Keys) throws(KDBXError) {
        var cipherKey = keys.cipherKey
        defer { PlatformCrypto.zeroize(&cipherKey) }
        do {
            if header.cipherID == chaCha20 {
                try ChaCha20(key: cipherKey, nonce: header.encryptionIV, counter: 0).xor(&data)
            } else {
                data = try PlatformCrypto.aes256CBCDecrypt(data, key: cipherKey, iv: header.encryptionIV)
            }
        } catch .invalidPadding, .invalidDataLength {
            throw .payloadCorrupted
        } catch .keystreamExhausted {
            // More than 2^32 ChaCha20 blocks (256 GiB): no valid file is that large.
            throw .payloadCorrupted
        } catch {
            throw .backendFailure
        }
    }
}
