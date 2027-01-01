// SPDX-License-Identifier: MPL-2.0
import Foundation

// Saving a database as KDBX 4.x (docs/specs/README.md §1.2, https://keepass.info/help/kb/kdbx.html): inner header and
// XML, compression, outer cipher, HMAC block stream, outer header with its SHA-256 and HMAC. Fresh master seed, IV,
// KDF seed and inner stream key on every save. The bytes are read back before they are returned (ADR 0004).
extension KDBXDatabase {
    /// The 4.x file of `database`, encrypted with `key` and the database's `saveSettings`; version by
    /// `outputVersion(for:upgradesKDBX3:)`. Read back and checked before it is returned.
    public static func save(
        _ database: Database, key: CompositeKey, options: KDBXSaveOptions
    ) throws(KDBXSaveError) -> Data {
        guard var settings = database.saveSettings else { throw .noSettings }
        try check(settings)
        let version = try outputVersion(for: database, upgradesKDBX3: options.upgradesKDBX3)
        settings.kdfParameters = try resalted(settings.kdfParameters)
        let parameters: KDFParameters
        do {
            parameters = try KDFParameters(
                dictionary: settings.kdfParameters, argon2MemoryCeilingBytes: options.argon2MemoryCeilingBytes)
        } catch {
            throw .kdf(error)
        }
        // The XML first: a character it cannot carry is refused before the KDF's cost. The writer recurses once per XML
        // level (groups, unknown fragments): it runs on a thread whose stack fits the read-back depth limit, which
        // bounds what can be read back; a deeper group tree is refused before writing.
        let limit = options.readBack.maximumXMLDepth
        let depth = database.groupXMLDepth
        guard depth <= limit else { throw .tooDeep(depth) }
        let frozenSettings = settings
        var plaintext = try onDeepStack(depth: min(limit, maximumStackLevels)) { () throws(KDBXSaveError) in
            try payload(database, settings: frozenSettings)
        }
        defer { PlatformCrypto.zeroize(&plaintext) }
        let layout = FileLayout(
            version: version, settings: settings, fileSeed: try random(32),
            iv: try random(settings.cipher == .aes256 ? PlatformCrypto.aesBlockLength : ChaCha20Core.nonceLength))
        let keys = try keys(key, parameters: parameters, fileSeed: layout.fileSeed, options: options)
        let file = try assemble(plaintext, layout: layout, keys: keys)
        try verify(
            file, layout: layout, keys: keys, expected: .init(plaintext: plaintext, census: DatabaseCensus(database)),
            options: options.readBack)
        return Data(file)
    }

    /// Stack bytes per XML level of the writer's recursion: a debug build on Linux uses about 6 KiB per group level
    /// (measured: a 512 KiB stack overflows below 100 levels); four times that, plus a base, keeps a margin.
    static let stackPerLevel = 24 * 1_024
    static let stackBase = 1_024 * 1_024
    /// The stack is sized for at most this many levels (97 MiB); a deeper limit is honoured by the read-back only.
    static let maximumStackLevels = 4_096

    /// Runs `body` on a thread with a stack for `depth` levels and waits for it. A secondary thread's default stack
    /// (512 KiB on Apple platforms) is too small for a deep tree.
    static func onDeepStack<T: Sendable>(
        depth: Int, _ body: @escaping @Sendable () throws(KDBXSaveError) -> T
    ) throws(KDBXSaveError) -> T {
        let box = ResultBox<T>()
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            box.result = Result { () throws(KDBXSaveError) in try body() }
            done.signal()
        }
        thread.stackSize = stackBase + depth * stackPerLevel
        thread.start()
        done.wait()
        guard let result = box.result else { throw .backendFailure }
        // The thread may still hold the box while it ends: its copy of a payload would keep the caller's wipe off it.
        box.result = nil
        return try result.get()
    }

    /// The writer thread's result; written once before the semaphore is signalled, taken after the wait.
    private final class ResultBox<T: Sendable>: @unchecked Sendable {
        var result: Result<T, KDBXSaveError>?
    }

    /// What the read-back of a save must find: the exact payload the writer produced, and a database with the census
    /// of the saved model.
    struct ReadBackExpectation {
        let plaintext: [UInt8]
        let census: DatabaseCensus
    }

    /// What the outer header of a save holds: the version, the settings (KDF already re-salted), the seed and IV.
    struct FileLayout {
        let version: FormatVersion
        let settings: KDBXSaveSettings
        let fileSeed: [UInt8]
        let iv: [UInt8]
    }

    /// Unknown header fields must not carry an ID the format defines: written back, they would be read as that field
    /// (an inner ID 3 as a pool binary) or break the header.
    static func check(_ settings: KDBXSaveSettings) throws(KDBXSaveError) {
        if let field = settings.unknownOuterFields.first(where: { $0.id != OuterHeader.FieldID.comment.rawValue
            && $0.id <= KDBXSaveSettings.lastKnownOuterID }) {
            throw .definedFieldID(field.id)
        }
        if let field = settings.unknownInnerFields.first(where: { $0.id <= InnerHeader.FieldID.binary.rawValue }) {
            throw .definedFieldID(field.id)
        }
    }

    /// The file around a payload (inner header and XML): compression, outer cipher, header, its SHA-256 and HMAC, the
    /// HMAC block stream.
    static func assemble(_ plaintext: [UInt8], layout: FileLayout, keys: KDBX4Keys) throws(KDBXSaveError) -> [UInt8] {
        var compressed = try compress(plaintext, settings: layout.settings)
        defer { PlatformCrypto.zeroize(&compressed) }
        var encrypted = try encrypt(compressed, settings: layout.settings, keys: keys, iv: layout.iv)
        defer { PlatformCrypto.zeroize(&encrypted) }
        var headerKey = keys.headerHMACKey()
        defer { PlatformCrypto.zeroize(&headerKey) }
        let header = OuterHeaderWriter.bytes(
            version: layout.version, settings: layout.settings, fileSeed: layout.fileSeed, iv: layout.iv)
        return header + PlatformCrypto.sha256(header) + PlatformCrypto.hmacSHA256(key: headerKey, message: header)
            + HMACBlockStream.encode(encrypted, keys: keys)
    }

    /// The version a save writes (KDBX-NOTES G8): 4.1 when the file was 4.1 (never downgraded) or a 4.1 feature is
    /// used, else 4.0. A 3.1 source needs `upgradesKDBX3` (`KDBXSaveOptions`); a minor above 4.1 is refused.
    public static func outputVersion(
        for database: Database, upgradesKDBX3: Bool = false
    ) throws(KDBXSaveError) -> FormatVersion {
        let source = database.formatVersion
        switch source.major {
        case 4 where source.minor <= 1: break
        case 3: guard upgradesKDBX3 else { throw .kdbx3RequiresUpgrade }
        default: throw .versionNotWritable(source)
        }
        return FormatVersion(major: 4, minor: database.writesKDBX41 ? 1 : 0)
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

    /// Inner header (fresh ChaCha20 stream, the pool compacted, G6) followed by the XML, written into one buffer.
    private static func payload(_ database: Database, settings: KDBXSaveSettings) throws(KDBXSaveError) -> [UInt8] {
        var database = database
        database.compactPool()
        var streamKey = try random(InnerHeaderWriter.streamKeyLength)
        defer { PlatformCrypto.zeroize(&streamKey) }
        let stream: InnerRandomStream
        do {
            stream = try InnerRandomStream(id: InnerRandomStream.Algorithm.chaCha20.rawValue, key: streamKey)
        } catch {
            throw .backendFailure
        }
        var header = InnerHeaderWriter.bytes(streamKey: streamKey, binaries: database.binaries, unknown: settings.unknownInnerFields)
        defer { PlatformCrypto.zeroize(&header) }
        do {
            return try DatabaseXMLWriter.write(database, stream: stream, after: header)
        } catch {
            throw .xml(error)
        }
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

    /// Reads the file back with the same keys (no second KDF): the header must hold what the keys were derived from
    /// (version, cipher, compression, seed, IV, KDF parameters, public custom data), its hash and HMAC must match,
    /// block stream, cipher and compression must give back the exact payload, the payload must parse as a database
    /// within `options`' limits and with every prefix declared (KDBX-NOTES G42), and that database must have the expected
    /// census (the saved model's).
    static func verify(
        _ file: [UInt8], layout: FileLayout, keys: KDBX4Keys, expected: ReadBackExpectation, options: KDBXOpenOptions
    ) throws(KDBXSaveError) {
        let plaintext = expected.plaintext
        let reread: Database
        do throws(KDBXError) {
            let header: OuterHeader
            do {
                header = try OuterHeader(bytes: file)
            } catch {
                throw .header(error)
            }
            guard header.version == layout.version, header.cipherID == layout.settings.cipherID,
                  header.compression == layout.settings.compression, header.masterSeed == layout.fileSeed,
                  header.encryptionIV == layout.iv, header.kdfParameters == layout.settings.kdfParameters,
                  header.publicCustomData == layout.settings.publicCustomData
            else { throw .headerCorrupted }
            let headerBytes = Array(file[header.byteRange])
            let stored = Array(file[header.byteRange.upperBound...].prefix(KDBXFile.headerAuthenticationLength))
            var headerKey = keys.headerHMACKey()
            defer { PlatformCrypto.zeroize(&headerKey) }
            let headerHash = PlatformCrypto.sha256(headerBytes)
            guard stored == headerHash + PlatformCrypto.hmacSHA256(key: headerKey, message: headerBytes) else {
                throw .headerCorrupted
            }
            var decrypted = try KDBXFile.decryptPayload(from: Data(file), header: header, keys: keys, options: options)
            defer { PlatformCrypto.zeroize(&decrypted) }
            guard PlatformCrypto.constantTimeEqual(decrypted, plaintext) else { throw .payloadCorrupted }
            reread = try Database(payload: DecryptedPayload(header: header, headerHash: headerHash, bytes: decrypted), options: options,
                                  refusesUndeclaredPrefixes: true)
        } catch {
            throw .verification(error)
        }
        guard DatabaseCensus(reread) == expected.census else { throw .structureMismatch }
    }
}
