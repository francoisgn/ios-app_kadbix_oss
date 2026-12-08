// SPDX-License-Identifier: MPL-2.0
import Foundation

// Saving a database as KDBX 4.x (docs/specs/README.md §1.2, https://keepass.info/help/kb/kdbx.html): inner header and
// XML, compression, outer cipher, HMAC block stream, outer header with its SHA-256 and HMAC. Fresh master seed, IV,
// KDF seed and inner stream key on every save. The bytes are read back before they are returned (ADR 0004).
extension KDBXDatabase {
    /// The 4.x file of `database`, encrypted with `key` and the database's `saveSettings`; version by
    /// `outputVersion(for:options:)`. Read back and checked before it is returned.
    public static func save(
        _ database: Database, key: CompositeKey, options: KDBXSaveOptions = .init()
    ) throws(KDBXSaveError) -> Data {
        guard var settings = database.saveSettings else { throw .noSettings }
        let version = try outputVersion(for: database, options: options)
        settings.kdfParameters = try resalted(settings.kdfParameters)
        let parameters: KDFParameters
        do {
            parameters = try KDFParameters(
                dictionary: settings.kdfParameters, argon2MemoryCeilingBytes: options.argon2MemoryCeilingBytes)
        } catch {
            throw .kdf(error)
        }
        let fileSeed = try random(32)
        let iv = try random(settings.cipher == .aes256 ? PlatformCrypto.aesBlockLength : ChaCha20Core.nonceLength)
        let header = OuterHeaderWriter.bytes(version: version, settings: settings, fileSeed: fileSeed, iv: iv)
        let keys = try keys(key, parameters: parameters, fileSeed: fileSeed, options: options)
        var plaintext = try payload(database, settings: settings)
        defer { PlatformCrypto.zeroize(&plaintext) }
        var compressed = try compress(plaintext, settings: settings)
        defer { PlatformCrypto.zeroize(&compressed) }
        var encrypted = try encrypt(compressed, settings: settings, keys: keys, iv: iv)
        defer { PlatformCrypto.zeroize(&encrypted) }
        var headerKey = keys.headerHMACKey()
        defer { PlatformCrypto.zeroize(&headerKey) }
        let file = header + PlatformCrypto.sha256(header) + PlatformCrypto.hmacSHA256(key: headerKey, message: header)
            + HMACBlockStream.encode(encrypted, keys: keys)
        try verify(file, version: version, keys: keys, plaintext: plaintext)
        return Data(file)
    }

    /// The version a save writes (KDBX-NOTES G8): 4.1 when the file was 4.1 (never downgraded) or a 4.1 feature is
    /// used, else 4.0. A 3.1 source needs `upgradesKDBX3`; a minor above 4.1 is refused.
    public static func outputVersion(
        for database: Database, options: KDBXSaveOptions = .init()
    ) throws(KDBXSaveError) -> FormatVersion {
        let source = database.formatVersion
        switch source.major {
        case 4 where source.minor <= 1: break
        case 3: guard options.upgradesKDBX3 else { throw .kdbx3RequiresUpgrade }
        default: throw .versionNotWritable(source)
        }
        let keeps41 = source.major == 4 && source.minor == 1
        return FormatVersion(major: 4, minor: keeps41 || database.usesKDBX41Features ? 1 : 0)
    }

    /// The KDF parameters with `S` replaced by fresh random bytes of the same length (a missing or non-bytes `S` is
    /// left for `KDFParameters` to refuse).
    static func resalted(_ dictionary: VariantDictionary) throws(KDBXSaveError) -> VariantDictionary {
        var items = dictionary.items
        if let index = items.firstIndex(where: { $0.key == "S" }), case .bytes(let old) = items[index].value {
            items[index] = .init(key: "S", value: .bytes(try random(old.count)))
        }
        do {
            return try VariantDictionary(version: dictionary.version, items: items)
        } catch {
            throw .kdf(.invalidParameter("S"))
        }
    }

    static func random(_ count: Int) throws(KDBXSaveError) -> [UInt8] {
        do {
            return try PlatformCrypto.randomBytes(count: count)
        } catch {
            throw .backendFailure
        }
    }

    private static func keys(
        _ key: CompositeKey, parameters: KDFParameters, fileSeed: [UInt8], options: KDBXSaveOptions
    ) throws(KDBXSaveError) -> KDBX4Keys {
        let openOptions = KDBXOpenOptions(
            argon2MemoryCeilingBytes: options.argon2MemoryCeilingBytes, shouldCancel: options.shouldCancel)
        var transformed: [UInt8]
        do {
            transformed = try KDBXFile.transformedKey(key, parameters: parameters, options: openOptions)
        } catch .cancelled {
            throw .cancelled
        } catch .kdf(let error) {
            throw .kdf(error)
        } catch {
            throw .backendFailure
        }
        defer { PlatformCrypto.zeroize(&transformed) }
        return KDBX4Keys(seed: fileSeed, transformedKey: transformed)
    }

    /// Inner header (fresh ChaCha20 stream, the pool deduplicated, G6) followed by the XML.
    private static func payload(_ database: Database, settings: KDBXSaveSettings) throws(KDBXSaveError) -> [UInt8] {
        var database = database
        database.deduplicatePool()
        var streamKey = try random(InnerHeaderWriter.streamKeyLength)
        defer { PlatformCrypto.zeroize(&streamKey) }
        let stream: InnerRandomStream
        do {
            stream = try InnerRandomStream(id: InnerRandomStream.Algorithm.chaCha20.rawValue, key: streamKey)
        } catch {
            throw .backendFailure
        }
        var bytes = InnerHeaderWriter.bytes(streamKey: streamKey, binaries: database.binaries, unknown: settings.unknownInnerFields)
        do {
            bytes += try DatabaseXMLWriter.write(database, stream: stream)
        } catch {
            PlatformCrypto.zeroize(&bytes)
            throw .xml(error)
        }
        return bytes
    }

    /// The payload as the header's compression field says (a copy when uncompressed, wiped by the caller).
    private static func compress(_ payload: [UInt8], settings: KDBXSaveSettings) throws(KDBXSaveError) -> [UInt8] {
        guard settings.compression == .gzip else { return payload }
        do {
            return try GZip.compress(payload)
        } catch {
            throw .compression(error)
        }
    }

    private static func encrypt(
        _ plaintext: [UInt8], settings: KDBXSaveSettings, keys: KDBX4Keys, iv: [UInt8]
    ) throws(KDBXSaveError) -> [UInt8] {
        var cipherKey = keys.cipherKey
        defer { PlatformCrypto.zeroize(&cipherKey) }
        do {
            switch settings.cipher {
            case .aes256:
                return try PlatformCrypto.aes256CBCEncrypt(plaintext, key: cipherKey, iv: iv)
            case .chaCha20:
                var data = plaintext
                try ChaCha20(key: cipherKey, nonce: iv, counter: 0).xor(&data)
                return data
            }
        } catch {
            throw .backendFailure
        }
    }

    /// Reads the file back with the same keys (no second KDF): header, its hash and HMAC, block stream, cipher and
    /// compression must give back the exact payload, and the payload must parse as a database.
    static func verify(_ file: [UInt8], version: FormatVersion, keys: KDBX4Keys, plaintext: [UInt8]) throws(KDBXSaveError) {
        let data = Data(file)
        do throws(KDBXError) {
            let header: OuterHeader
            do {
                header = try OuterHeader(bytes: file)
            } catch {
                throw .header(error)
            }
            let headerBytes = Array(file[header.byteRange])
            let stored = file[header.byteRange.upperBound...].prefix(KDBXFile.headerAuthenticationLength)
            var headerKey = keys.headerHMACKey()
            defer { PlatformCrypto.zeroize(&headerKey) }
            guard header.version == version,
                  Array(stored) == PlatformCrypto.sha256(headerBytes) + PlatformCrypto.hmacSHA256(key: headerKey, message: headerBytes)
            else { throw .headerCorrupted }
            var decrypted = try KDBXFile.decryptPayload(from: data, header: header, keys: keys, options: .init())
            defer { PlatformCrypto.zeroize(&decrypted) }
            guard PlatformCrypto.constantTimeEqual(decrypted, plaintext) else { throw .payloadCorrupted }
            _ = try Database(payload: DecryptedPayload(header: header, headerHash: PlatformCrypto.sha256(headerBytes), bytes: decrypted))
        } catch {
            throw .verification(error)
        }
    }
}
