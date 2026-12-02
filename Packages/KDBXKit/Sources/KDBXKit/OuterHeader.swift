// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Why bytes are not a readable KDBX outer header.
public enum OuterHeaderError: Error, Equatable, Sendable {
    /// The 12-byte preamble is not an openable KDBX file.
    case signature(FileSignatureError)
    /// A field's ID, length or value runs past the end of the bytes.
    case truncated
    /// The bytes end on a field boundary with no end-of-header field (ID 0).
    case missingEndOfHeader
    /// A KDBX 4 field length is a negative Int32.
    case negativeLength(fieldID: UInt8)
    /// A field this library reads appears twice (KDBX-NOTES G15).
    case duplicateField(UInt8)
    /// A field this library reads has the wrong size or an unknown value.
    case invalidField(UInt8)
    /// A field needed to open the file is absent.
    case missingField(UInt8)
    /// The variant dictionary of field 11 or 12 is malformed.
    case variantDictionary(fieldID: UInt8, VariantDictionaryError)
}

/// One outer header field exactly as stored: its ID and value bytes.
public struct HeaderField: Sendable, Equatable {
    public let id: UInt8
    public let value: [UInt8]

    /// Creates a field.
    public init(id: UInt8, value: [UInt8]) {
        self.id = id
        self.value = value
    }
}

/// The outer (plaintext) header of a KDBX file: the preamble, then TLV fields up to the end-of-header field.
///
/// Field layout: `id (UInt8) ‖ length ‖ value`, length Int32 in KDBX 4 (docs/specs/README.md §1.2) and UInt16 in
/// KDBX 3.1 (§1.8). Fields are read in any order (KDBX-NOTES G5); every field, unknown IDs included, is kept raw
/// in file order so that a writer can reproduce it (G4). Known fields are also exposed typed.
public struct OuterHeader: Sendable, Equatable {
    /// Field IDs (§1.2 for KDBX 4; IDs 5, 6, 8, 9, 10 are the KDBX 3.1 fields of §1.8 and KDBX-NOTES G1).
    public enum FieldID: UInt8, Sendable {
        /// End of header, exactly once and last; its value is kept.
        case endOfHeader = 0
        /// KDBX 3.1 comment, kept raw only.
        case comment = 1
        /// Outer cipher UUID, 16 bytes.
        case cipherID = 2
        /// Compression flags, UInt32.
        case compression = 3
        /// Master seed, 32 bytes (the spec's own name, §1.2, kept for traceability).
        case masterSeed = 4 // swiftlint:disable:this inclusive_language
        /// KDBX 3.1 AES-KDF seed.
        case transformSeed = 5
        /// KDBX 3.1 AES-KDF rounds, UInt64.
        case transformRounds = 6
        /// Encryption IV or nonce.
        case encryptionIV = 7
        /// KDBX 3.1 inner random stream key.
        case protectedStreamKey = 8
        /// KDBX 3.1 stream start bytes.
        case streamStartBytes = 9
        /// KDBX 3.1 inner random stream ID, UInt32.
        case innerRandomStreamID = 10
        /// KDBX 4 KDF parameters, a variant dictionary.
        case kdfParameters = 11
        /// KDBX 4 public custom data, a variant dictionary.
        case publicCustomData = 12

        /// The IDs read typed for a major version; any other ID is kept raw only.
        static func typed(major: UInt16) -> Set<FieldID> {
            let common: Set<FieldID> = [.cipherID, .compression, .masterSeed, .encryptionIV]
            return major >= 4
                ? common.union([.kdfParameters, .publicCustomData])
                : common.union([.transformSeed, .transformRounds, .protectedStreamKey, .streamStartBytes, .innerRandomStreamID])
        }
    }

    /// Compression of the payload (field 3, §1.2): 0 none, 1 GZip.
    public enum CompressionAlgorithm: UInt32, Sendable {
        case none = 0
        case gzip = 1
    }

    /// KDBX 3.1 fields that moved elsewhere in KDBX 4 (§1.8).
    public struct Legacy: Sendable, Equatable {
        /// AES-KDF seed (field 5).
        public let transformSeed: [UInt8]
        /// AES-KDF rounds (field 6).
        public let transformRounds: UInt64
        /// Inner random stream key (field 8).
        public let protectedStreamKey: [UInt8]
        /// Stream start bytes (field 9).
        public let streamStartBytes: [UInt8]
        /// Inner random stream ID (field 10).
        public let innerRandomStreamID: UInt32
    }

    /// Format version from the preamble.
    public let version: FormatVersion
    /// Every field in file order, unknown IDs and the end field included.
    public let fields: [HeaderField]
    /// The header's bytes, preamble through end field, as offsets from the start of the input (header hash, HMAC).
    public let byteRange: Range<Int>
    /// Outer cipher (field 2).
    public let cipherID: UUID
    /// Payload compression (field 3).
    public let compression: CompressionAlgorithm
    /// Master seed (field 4), 32 bytes; the spec's own name (§1.2), kept for traceability.
    public let masterSeed: [UInt8] // swiftlint:disable:this inclusive_language
    /// Encryption IV or nonce (field 7): 16 bytes for AES, 12 for ChaCha20 (§1.2); always 16 in KDBX 3.1 (§1.8).
    public let encryptionIV: [UInt8]
    /// KDF parameters (field 11), KDBX 4 only.
    public let kdfParameters: VariantDictionary?
    /// Public custom data (field 12), KDBX 4 only, optional.
    public let publicCustomData: VariantDictionary?
    /// The KDBX 3.1 fields, nil for KDBX 4.
    public let legacy: Legacy?

    /// Fields not read typed for this version (unknown IDs, the 3.1 comment, 3.1 IDs in a KDBX 4 file), in order.
    public var unknownFields: [HeaderField] {
        let typed = FieldID.typed(major: version.major)
        return fields.filter { field in
            guard let id = FieldID(rawValue: field.id) else { return true }
            return id != .endOfHeader && !typed.contains(id)
        }
    }

    /// Parses the header from the first bytes of a file; the bytes after the end field are ignored.
    public init<Bytes: RandomAccessCollection<UInt8>>(bytes: Bytes) throws(OuterHeaderError) where Bytes.Index == Int {
        let signature: FileSignature
        do {
            signature = try FileSignature(bytes: bytes)
        } catch {
            throw .signature(error)
        }
        var reader = ByteReader(bytes)
        _ = reader.readBytes(FileSignature.byteCount)
        let major = signature.version.major
        let typed = FieldID.typed(major: major)
        var fields: [HeaderField] = []
        var values: [FieldID: [UInt8]] = [:]
        while true {
            guard let id = reader.read(UInt8.self) else { throw .missingEndOfHeader }
            let value = try Self.readValue(of: id, wideLength: major >= 4, from: &reader)
            fields.append(HeaderField(id: id, value: value))
            if id == FieldID.endOfHeader.rawValue { break }
            if let known = FieldID(rawValue: id), typed.contains(known) {
                guard values[known] == nil else { throw .duplicateField(id) }
                values[known] = value
            }
        }
        let decoder = Decoder(values: values)
        self.version = signature.version
        self.fields = fields
        self.byteRange = 0..<reader.offset
        self.cipherID = try decoder.uuid(.cipherID)
        guard let compression = CompressionAlgorithm(rawValue: try decoder.integer(.compression, as: UInt32.self)) else {
            throw .invalidField(FieldID.compression.rawValue)
        }
        self.compression = compression
        self.masterSeed = try decoder.bytes(.masterSeed, sizes: [32])
        if major >= 4 {
            self.encryptionIV = try decoder.bytes(.encryptionIV, sizes: [12, 16])
            self.kdfParameters = try decoder.dictionary(.kdfParameters)
            self.publicCustomData = values[.publicCustomData] == nil ? nil : try decoder.dictionary(.publicCustomData)
            self.legacy = nil
        } else {
            self.encryptionIV = try decoder.bytes(.encryptionIV, sizes: [16])
            self.kdfParameters = nil
            self.publicCustomData = nil
            // Sizes of fields 5, 8 and 9 are not stated by the official pages (§1.8, KDBX-NOTES G1): not enforced here.
            self.legacy = Legacy(
                transformSeed: try decoder.bytes(.transformSeed),
                transformRounds: try decoder.integer(.transformRounds, as: UInt64.self),
                protectedStreamKey: try decoder.bytes(.protectedStreamKey),
                streamStartBytes: try decoder.bytes(.streamStartBytes),
                innerRandomStreamID: try decoder.integer(.innerRandomStreamID, as: UInt32.self))
        }
    }

    /// Reads `length ‖ value` after a field ID: Int32 length in KDBX 4 (§1.2), UInt16 in KDBX 3.1 (§1.8).
    private static func readValue<Bytes>(
        of id: UInt8, wideLength: Bool, from reader: inout ByteReader<Bytes>
    ) throws(OuterHeaderError) -> [UInt8] {
        let length: Int
        if wideLength {
            guard let wide = reader.read(Int32.self) else { throw .truncated }
            guard wide >= 0 else { throw .negativeLength(fieldID: id) }
            length = Int(wide)
        } else {
            guard let narrow = reader.read(UInt16.self) else { throw .truncated }
            length = Int(narrow)
        }
        guard let value = reader.readBytes(length) else { throw .truncated }
        return value
    }

    /// Typed access to the values of the known fields, with the error for a missing or malformed one.
    private struct Decoder {
        let values: [FieldID: [UInt8]]

        func bytes(_ id: FieldID, sizes: Set<Int>? = nil) throws(OuterHeaderError) -> [UInt8] {
            guard let value = values[id] else { throw .missingField(id.rawValue) }
            if let sizes, !sizes.contains(value.count) { throw .invalidField(id.rawValue) }
            return value
        }

        func integer<T: FixedWidthInteger>(_ id: FieldID, as _: T.Type) throws(OuterHeaderError) -> T {
            guard let value = T(littleEndianBytes: try bytes(id)) else { throw .invalidField(id.rawValue) }
            return value
        }

        func uuid(_ id: FieldID) throws(OuterHeaderError) -> UUID {
            let raw = try bytes(id, sizes: [16])
            return UUID(uuid: raw.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
        }

        func dictionary(_ id: FieldID) throws(OuterHeaderError) -> VariantDictionary {
            let raw = try bytes(id)
            do {
                return try VariantDictionary(bytes: raw)
            } catch {
                throw .variantDictionary(fieldID: id.rawValue, error)
            }
        }
    }
}
