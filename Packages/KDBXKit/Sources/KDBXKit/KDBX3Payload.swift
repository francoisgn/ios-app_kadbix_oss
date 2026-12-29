// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Opening a KDBX 3.1 file up to its XML (docs/specs/README.md §1.8, KDBX-NOTES G1; read-only support).
///
/// The official pages give only the deltas from KDBX 4 (https://keepass.info/help/kb/kdbx_4.html): AES-KDF seed and
/// rounds in header fields 5 and 6, a 16-byte IV, no header HMAC (the header's SHA-256 is in the XML,
/// `Meta/HeaderHash`), blocks checked by a SHA-256 after decryption, the inner stream ID and key in the outer header.
/// The rest is the derived fact of docs/specs/derived/KEEFORGE-132966f.md §G1.3/§G1.4, confirmed black-box on the
/// KeePassXC 2.7.6 files (`KDBX3FileTests`): cipher key = SHA-256(master seed ‖ T), the plaintext starts with the 32
/// bytes of field 9 (the only key check), then the hashed block stream (`HashedBlockStream`), then GZip per field 3.
enum KDBX3Payload {
    /// The only KDBX 3 minor with a source and samples (§1.8, G1).
    static let supportedMinor: UInt16 = 1
    /// Field 9 (derived G1.2, 32 bytes in every fixture): shorter would weaken the key check, so it is enforced.
    static let streamStartBytesLength = 32
    /// Field 5 is the AES-256 key of AES-KDF (§1.2: `S` Byte[32]).
    static let transformSeedLength = 32

    /// Decrypts a parsed KDBX 3.1 file with `key`. Order: cheap structural checks (minor version, cipher and IV,
    /// fields 5 and 9, ciphertext whole blocks), then the KDF, then `decryptPayload(from:header:transformedKey:options:)`.
    static func decryptPayload(
        from data: Data, header: OuterHeader, key: CompositeKey, options: KDBXOpenOptions
    ) throws(KDBXError) -> DecryptedPayload {
        _ = try check(data, header: header)
        var transformed = try transformedKey(header: header, key: key, options: options)
        defer { PlatformCrypto.zeroize(&transformed) }
        return try decryptPayload(from: data, header: header, transformedKey: transformed, options: options)
    }

    /// T = AES-KDF(R) with the seed of field 5 and the rounds of field 6 (§1.8: "KDBX 3.1 only supports AES-KDF"); the
    /// rounds are never bounded (K9) and `shouldCancel` is asked as for KDBX 4 (K1). The seed's 32 bytes are checked by
    /// `check`, which runs first on the entry point's path. The caller wipes T.
    static func transformedKey(header: OuterHeader, key: CompositeKey, options: KDBXOpenOptions) throws(KDBXError) -> [UInt8] {
        let legacy = try legacyFields(header)
        let parameters = KDFParameters.aesKDF(seed: legacy.transformSeed, rounds: legacy.transformRounds)
        return try KDBXFile.transformedKey(key, parameters: parameters, options: options)
    }

    /// The stages after the KDF: decrypt, compare the stream start bytes in constant time, check every block's hash,
    /// decompress. A bad padding and a start-bytes mismatch are both `wrongKeyOrCorrupted` (3.1 has no MAC to tell a
    /// wrong key from damage); after the start bytes match, errors are damage. `shouldCancel` is asked before
    /// decrypting, before each block and during decompression.
    static func decryptPayload(
        from data: Data, header: OuterHeader, transformedKey: [UInt8], options: KDBXOpenOptions
    ) throws(KDBXError) -> DecryptedPayload {
        let legacy = try check(data, header: header)
        if options.shouldCancel() { throw .cancelled }
        // Same cipher key as KDBX 4 (derived G1.3: SHA-256(master seed ‖ T)); the HMAC keys are not used.
        let keys = KDBX4Keys(seed: header.masterSeed, transformedKey: transformedKey)
        var plaintext = Array(data[header.byteRange.upperBound...])
        defer { PlatformCrypto.zeroize(&plaintext) }
        do {
            try KDBXFile.decrypt(&plaintext, header: header, keys: keys)
        } catch .payloadCorrupted {
            throw .wrongKeyOrCorrupted
        }
        guard plaintext.count >= streamStartBytesLength,
              PlatformCrypto.constantTimeEqual(Array(plaintext[0..<streamStartBytesLength]), legacy.streamStartBytes) else {
            throw .wrongKeyOrCorrupted
        }
        let blocks: [UInt8]
        do {
            blocks = try HashedBlockStream.decode(plaintext[streamStartBytesLength...], shouldCancel: options.shouldCancel)
        } catch .cancelled {
            throw .cancelled
        } catch {
            throw .hashedBlockStream(error)
        }
        let xml = try KDBXFile.decompress(consume blocks, header: header, options: options)
        return DecryptedPayload(header: header, headerHash: PlatformCrypto.sha256(Array(data[header.byteRange])), bytes: xml)
    }

    /// The checks that need no key, in order; returns the 3.1 fields.
    private static func check(_ data: Data, header: OuterHeader) throws(KDBXError) -> OuterHeader.Legacy {
        guard header.version.minor == supportedMinor else { throw .versionNotSupportedYet(header.version) }
        // AES-256 (or a later 16-byte-block cipher); ChaCha20 is refused by its IV length: a 3.1 IV is 16 bytes (§1.8).
        try KDBXFile.checkCipher(header)
        let legacy = try legacyFields(header)
        guard legacy.streamStartBytes.count == streamStartBytesLength else {
            throw .header(.invalidField(OuterHeader.FieldID.streamStartBytes.rawValue))
        }
        guard legacy.transformSeed.count == transformSeedLength else {
            throw .header(.invalidField(OuterHeader.FieldID.transformSeed.rawValue))
        }
        let ciphertextLength = data.count - header.byteRange.upperBound
        guard ciphertextLength > 0, ciphertextLength.isMultiple(of: PKCS7.blockLength) else { throw .truncated }
        return legacy
    }

    /// `OuterHeader` requires fields 5 to 10 for major 3; nil means a KDBX 4 header, which never comes here.
    private static func legacyFields(_ header: OuterHeader) throws(KDBXError) -> OuterHeader.Legacy {
        guard let legacy = header.legacy else { throw .header(.missingField(OuterHeader.FieldID.transformSeed.rawValue)) }
        return legacy
    }
}

extension DecryptedPayload {
    /// KDBX 3.1: the inner random stream ID (outer header field 10; 2 = Salsa20), for the inner stream (LOT-009). Nil
    /// for KDBX 4, whose stream is in the inner header.
    public var legacyInnerStreamID: UInt32? { header.legacy?.innerRandomStreamID }
    /// KDBX 3.1: the raw inner random stream key (outer header field 8), not yet hashed. Nil for KDBX 4.
    public var legacyInnerStreamKey: [UInt8]? { header.legacy?.protectedStreamKey }

    /// KDBX 3.1: a fresh inner stream from fields 10 and 8 (§1.8), to be used once, in document order. Nil for KDBX 4,
    /// whose stream comes from `innerHeader().makeInnerRandomStream()`.
    public func makeLegacyInnerRandomStream() throws(InnerRandomStreamError) -> InnerRandomStream? {
        guard let legacy = header.legacy else { return nil }
        return try InnerRandomStream(id: legacy.innerRandomStreamID, key: legacy.protectedStreamKey)
    }
}
