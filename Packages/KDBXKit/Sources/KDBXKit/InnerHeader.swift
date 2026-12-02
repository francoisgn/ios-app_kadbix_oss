// SPDX-License-Identifier: MPL-2.0

/// Why the start of a KDBX 4 payload is not a readable inner header.
public enum InnerHeaderError: Error, Equatable, Sendable {
    /// The payload is not KDBX 4: KDBX 3.1 has no inner header (its stream ID and key are outer header fields 10, 8).
    case notKDBX4(FormatVersion)
    /// A field's ID, length or value runs past the end of the payload.
    case truncated
    /// The payload ends on a field boundary with no end field (ID 0).
    case missingEndOfHeader
    /// A field length is a negative Int32.
    case negativeLength(fieldID: UInt8)
    /// The stream ID (1) or the stream key (2) appears twice: which one masks the values would be a guess (G15 rule).
    case duplicateField(UInt8)
    /// The stream ID (1) or the stream key (2) is absent.
    case missingField(UInt8)
    /// The stream ID is not 4 bytes, or a binary has no flags byte.
    case invalidField(UInt8)
    /// The stream ID is not one kdbx.html lists (2 Salsa20, 3 ChaCha20).
    case unsupportedStreamID(UInt32)
}

// LOT-013: the writer adds a public initialiser (new binaries, flags) and writes the pool deduplicated (G6).
/// One binary of the inner header (field 3, kdbx.html "Inner header"): a flags byte, then the content. The XML refers
/// to it by its zero-based index in `InnerHeader.binaries`.
public struct InnerBinary: Sendable {
    /// The flags byte as stored; bits other than 0x01 are kept for a writer to reproduce (KDBX-NOTES G4).
    public let flags: UInt8
    private let storage: Storage

    private enum Storage {
        case plain([UInt8])
        /// Flag 0x01: kept in wipeable storage (AGENTS.md §3.8, best effort as for `SecretBytes`).
        case protected(SecretBytes)
    }

    init(flags: UInt8, content: consuming [UInt8]) {
        self.flags = flags
        storage = flags & Self.protectFlag != 0 ? .protected(SecretBytes(content)) : .plain(content)
    }

    /// kdbx.html: "The flag 0x01 indicates that the binary content should be protected in the process memory."
    static let protectFlag: UInt8 = 0x01

    /// True when the writer asked for the content to be protected in memory (flag 0x01).
    public var protectInMemory: Bool { flags & Self.protectFlag != 0 }

    /// The content. Read it without keeping a copy when `protectInMemory`: a copy is not wiped.
    public var content: [UInt8] {
        switch storage {
        case .plain(let bytes): bytes
        case .protected(let secret): secret.bytes
        }
    }
}

// LOT-013: the writer builds a fresh inner header (new stream key); the parsed key stays internal.
/// The inner header at the start of a decrypted KDBX 4 payload (docs/specs/README.md §1.2,
/// https://keepass.info/help/kb/kdbx.html "Inner header"): `t (UInt8) ‖ s (Int32) ‖ V` fields up to the end field 0;
/// field 1 the inner stream ID (4 bytes), 2 the inner stream key, 3 a binary. The XML document follows it.
///
/// Fields are read in any order (pykeepass writes binaries before field 1, LOT-008). Binaries repeat and keep their
/// order; identical binaries are not merged on read, since the XML refers to them by index (KDBX-NOTES G6: merging is
/// the writer's). Unknown IDs are kept raw (G4).
public struct InnerHeader: Sendable {
    /// Field IDs of kdbx.html "Inner header".
    enum FieldID: UInt8 {
        case endOfHeader = 0
        case innerRandomStreamID = 1
        case innerRandomStreamKey = 2
        case binary = 3
    }

    /// The inner stream cipher (field 1).
    public let streamAlgorithm: InnerRandomStream.Algorithm
    /// The inner stream key K (field 2), in wipeable storage.
    private let streamKeyStorage: SecretBytes
    /// The binaries (fields 3), in file order: index i is the XML's binary reference i.
    public let binaries: [InnerBinary]
    /// Fields with an ID this library does not know, in file order.
    public let unknownFields: [HeaderField]
    /// The end field's value: empty as KeePass writes it; kept if not.
    public let endValue: [UInt8]
    /// Offset of the XML document from the start of the given bytes: the inner header's length.
    public let xmlOffset: Int

    /// The inner stream key K; internal, the public way to use it is `makeInnerRandomStream()`.
    var streamKey: [UInt8] { streamKeyStorage.bytes }

    /// Parses the inner header at the start of `bytes` (a decrypted, decompressed KDBX 4 payload); what follows it is
    /// the XML. Every length is checked against the remaining bytes before anything is allocated.
    public init<Bytes: RandomAccessCollection<UInt8>>(bytes: Bytes) throws(InnerHeaderError) where Bytes.Index == Int {
        var reader = ByteReader(bytes)
        var fields = Fields()
        while true {
            guard let id = reader.read(UInt8.self) else { throw .missingEndOfHeader }
            guard let length = reader.read(Int32.self) else { throw .truncated }
            guard length >= 0 else { throw .negativeLength(fieldID: id) }
            guard let range = reader.readRange(Int(length)) else { throw .truncated }
            if id == FieldID.endOfHeader.rawValue {
                endValue = Array(bytes[range])
                xmlOffset = reader.offset
                break
            }
            try fields.add(id: id, value: bytes[range])
        }
        guard let streamID = fields.streamID else { throw .missingField(FieldID.innerRandomStreamID.rawValue) }
        guard let streamKey = fields.streamKey else { throw .missingField(FieldID.innerRandomStreamKey.rawValue) }
        guard let algorithm = InnerRandomStream.Algorithm(rawValue: streamID) else { throw .unsupportedStreamID(streamID) }
        streamAlgorithm = algorithm
        streamKeyStorage = streamKey
        binaries = fields.binaries
        unknownFields = fields.unknownFields
    }

    /// The fields read so far, before the end field.
    private struct Fields {
        var streamID: UInt32?
        var streamKey: SecretBytes?
        var binaries: [InnerBinary] = []
        var unknownFields: [HeaderField] = []

        mutating func add<Value: Collection<UInt8>>(id: UInt8, value: Value) throws(InnerHeaderError) {
            switch FieldID(rawValue: id) {
            case .innerRandomStreamID:
                guard streamID == nil else { throw .duplicateField(id) }
                guard let decoded = UInt32(littleEndianBytes: Array(value)) else { throw .invalidField(id) }
                streamID = decoded
            case .innerRandomStreamKey:
                guard streamKey == nil else { throw .duplicateField(id) }
                streamKey = SecretBytes(Array(value))
            case .binary:
                // kdbx.html: the value is f ‖ C, a flags byte then the content (copied once, straight into storage).
                guard let flags = value.first else { throw .invalidField(id) }
                binaries.append(InnerBinary(flags: flags, content: Array(value.dropFirst())))
            case .endOfHeader, nil: // the end field never comes here: `init` stops on it
                unknownFields.append(HeaderField(id: id, value: Array(value)))
            }
        }
    }

    /// A fresh inner stream for this file's protected values, to be used once, in document order.
    public func makeInnerRandomStream() throws(InnerRandomStreamError) -> InnerRandomStream {
        try InnerRandomStream(id: streamAlgorithm.rawValue, key: streamKey)
    }
}

extension DecryptedPayload {
    /// Parses the inner header of a KDBX 4 payload; the XML is `bytes[innerHeader.xmlOffset...]` (LOT-010).
    public func innerHeader() throws(InnerHeaderError) -> InnerHeader {
        guard header.version.major >= 4 else { throw .notKDBX4(header.version) }
        return try InnerHeader(bytes: bytes)
    }
}
