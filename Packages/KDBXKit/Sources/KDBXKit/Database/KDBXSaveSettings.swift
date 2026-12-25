// SPDX-License-Identifier: MPL-2.0
import Foundation

/// The outer settings a database is saved with: the file's own when it was opened (`Database.saveSettings`), so a
/// save keeps its cipher, compression, KDF and the header content this library does not model (KDBX-NOTES G4).
public struct KDBXSaveSettings: Sendable {
    /// The outer ciphers this library writes (kdbx.html "Encryption").
    public enum Cipher: Sendable, Equatable {
        /// AES-256-CBC, PKCS#7 padding, 16-byte IV.
        case aes256
        /// ChaCha20, 12-byte nonce, block counter 0.
        case chaCha20
    }

    /// The outer cipher (header field 2).
    public var cipher: Cipher
    /// The compression of the payload (header field 3).
    public var compression: OuterHeader.CompressionAlgorithm
    /// The KDF parameters (header field 11). Each save replaces the seed or salt `S` with fresh random bytes of the
    /// same length; every other item, unknown ones included, is written as given.
    public var kdfParameters: VariantDictionary
    /// The public custom data (header field 12), written only when present.
    public var publicCustomData: VariantDictionary?
    /// Outer header fields with an ID this library does not model (1, the comment, and IDs above 12), in file order:
    /// written back in ascending ID order (G5). The legacy IDs 5, 6, 8, 9 and 10 mean nothing in KDBX 4 (kdbx.html:
    /// "used in previous versions") and are not kept.
    public var unknownOuterFields: [HeaderField]
    /// Inner header fields with an ID this library does not know, in file order: written after the binaries.
    public var unknownInnerFields: [HeaderField]

    public init(
        cipher: Cipher, compression: OuterHeader.CompressionAlgorithm, kdfParameters: VariantDictionary,
        publicCustomData: VariantDictionary? = nil, unknownOuterFields: [HeaderField] = [],
        unknownInnerFields: [HeaderField] = []
    ) {
        self.cipher = cipher
        self.compression = compression
        self.kdfParameters = kdfParameters
        self.publicCustomData = publicCustomData
        self.unknownOuterFields = unknownOuterFields
        self.unknownInnerFields = unknownInnerFields
    }

    /// The settings of an opened file; nil when its cipher is not one this library writes (Twofish, #64). A KDBX 3.1
    /// header gives AES-KDF with its transform rounds (fields 5, 6): the settings of its 4.x upgrade
    /// (`format.kdbx31_save`).
    init?(header: OuterHeader, innerHeader: InnerHeader?) {
        switch header.cipherID {
        case KDBXFile.aes256: cipher = .aes256
        case KDBXFile.chaCha20: cipher = .chaCha20
        default: return nil
        }
        compression = header.compression
        if let dictionary = header.kdfParameters {
            kdfParameters = dictionary
        } else if let legacy = header.legacy, let dictionary = try? VariantDictionary(items: [
            .init(key: "$UUID", value: .bytes(KDFParameters.aesKDFUUID)),
            .init(key: "R", value: .uint64(legacy.transformRounds)),
            .init(key: "S", value: .bytes(legacy.transformSeed))
        ]) {
            kdfParameters = dictionary
        } else {
            return nil
        }
        publicCustomData = header.publicCustomData
        unknownOuterFields = header.fields.filter { $0.id == OuterHeader.FieldID.comment.rawValue || $0.id > Self.lastKnownOuterID }
        unknownInnerFields = innerHeader?.unknownFields ?? []
    }

    /// The cipher's UUID (header field 2).
    var cipherID: UUID { cipher == .aes256 ? KDBXFile.aes256 : KDBXFile.chaCha20 }

    /// The highest outer header ID kdbx.html defines (12, public custom data).
    static let lastKnownOuterID = OuterHeader.FieldID.publicCustomData.rawValue
}

/// How a database is saved. The Argon2 memory ceiling, `readBack` and `shouldCancel` have no default (#363), as for
/// `KDBXOpenOptions`.
public struct KDBXSaveOptions: Sendable {
    /// Allows saving a database read from KDBX 3.1, as KDBX 4.x. The app writes that copy to a new file and leaves the
    /// original untouched (owner decision `format.kdbx31_save`); without this flag such a save is refused.
    public var upgradesKDBX3: Bool
    /// The Argon2 memory ceiling, as for opening.
    public var argon2MemoryCeilingBytes: UInt64
    /// Polled during the KDF; true stops the save with `KDBXSaveError.cancelled`.
    public var shouldCancel: @Sendable () -> Bool
    /// The limits of the read-back check (XML depth, element and unknown-content budgets, decompressed size): pass the
    /// options the database was opened with, so that what opened also saves.
    public var readBack: KDBXOpenOptions

    public init(
        upgradesKDBX3: Bool = false, argon2MemoryCeilingBytes: UInt64, readBack: KDBXOpenOptions,
        shouldCancel: @escaping @Sendable () -> Bool
    ) {
        self.upgradesKDBX3 = upgradesKDBX3
        self.argon2MemoryCeilingBytes = argon2MemoryCeilingBytes
        self.readBack = readBack
        self.shouldCancel = shouldCancel
    }
}

/// Why a database is not saved. Nothing is returned, so nothing half-written can reach the disk.
public enum KDBXSaveError: Error, Equatable, Sendable {
    /// The database has no `saveSettings` (its cipher is not one this library writes).
    case noSettings
    /// The database was read from KDBX 3.1 and `KDBXSaveOptions.upgradesKDBX3` is false (`format.kdbx31_save`).
    case kdbx3RequiresUpgrade
    /// The database was read from a version this library does not write (a minor above 4.1): writing 4.1 would
    /// downgrade it (KDBX-NOTES G8).
    case versionNotWritable(FormatVersion)
    /// The model nests deeper (XML levels) than `KDBXSaveOptions.readBack.maximumXMLDepth`: the file could not be read
    /// back within those limits.
    case tooDeep(Int)
    /// An unknown header field carries an ID the format defines (outer 0, 2–12; inner 0–3).
    case definedFieldID(UInt8)
    /// The KDF parameters are not usable.
    case kdf(KDFError)
    /// `shouldCancel` returned true.
    case cancelled
    /// The XML document cannot be written.
    case xml(DatabaseXMLWriteError)
    /// The payload does not compress.
    case compression(GZipError)
    /// The platform's random generator or cipher failed.
    case backendFailure
    /// The written bytes did not read back to the same payload (ADR 0004: never report a save that does not verify).
    case verification(KDBXError)
    /// The written bytes read back to a database that does not hold the saved model: a group, an entry, a history
    /// item, a field, an attachment, a deleted object or a custom icon missing, added, out of order or under another
    /// parent (`DatabaseCensus`).
    case structureMismatch
}
