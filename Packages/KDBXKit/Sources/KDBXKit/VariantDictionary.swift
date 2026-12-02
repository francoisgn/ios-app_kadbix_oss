// SPDX-License-Identifier: MPL-2.0

/// Why bytes are not a readable variant dictionary.
public enum VariantDictionaryError: Error, Equatable, Sendable {
    /// The bytes end before the version, an item or the terminator.
    case truncated
    /// The critical (high) byte of the version is not 0x01 (docs/specs/README.md §1.2: refuse if unsupported).
    case unsupportedVersion(UInt16)
    /// A key or value length is a negative Int32.
    case negativeLength
    /// A key is not valid UTF-8.
    case invalidKey
    /// A value does not fit its type: wrong width, a Bool other than 0 or 1, a String that is not UTF-8.
    case invalidValue(key: String)
    /// The same key bytes appear twice, so a lookup would be ambiguous (KDBX-NOTES G15).
    case duplicateKey(String)
    /// Bytes follow the 0x00 terminator, which could not be written back.
    case trailingBytes
}

/// KDBX 4 variant dictionary: typed key/value items in file order (docs/specs/README.md §1.2, kdbx.html).
///
/// Used by the KDF parameters (header ID 11) and the public custom data (ID 12). Unknown value types are kept raw
/// and reported, and `serialized()` writes back exactly the bytes that were read (KDBX-NOTES G4).
public struct VariantDictionary: Sendable, Equatable {
    /// A typed value; `unknown` keeps a type this library does not know, with its raw bytes.
    public enum Value: Sendable, Equatable {
        case uint32(UInt32)
        case uint64(UInt64)
        case bool(Bool)
        case int32(Int32)
        case int64(Int64)
        case string(String)
        case bytes([UInt8])
        case unknown(type: UInt8, raw: [UInt8])

        /// The type byte of the spec (§1.2): 0x04 UInt32, 0x05 UInt64, 0x08 Bool, 0x0C Int32, 0x0D Int64,
        /// 0x18 String, 0x42 Byte[].
        var typeCode: UInt8 {
            switch self {
            case .uint32: 0x04
            case .uint64: 0x05
            case .bool: 0x08
            case .int32: 0x0C
            case .int64: 0x0D
            case .string: 0x18
            case .bytes: 0x42
            case .unknown(let type, _): type
            }
        }

        /// The value's bytes as stored in the file.
        var encoded: [UInt8] {
            var bytes: [UInt8] = []
            switch self {
            case .uint32(let value): bytes.appendLittleEndian(value)
            case .uint64(let value): bytes.appendLittleEndian(value)
            case .bool(let value): bytes.append(value ? 1 : 0)
            case .int32(let value): bytes.appendLittleEndian(value)
            case .int64(let value): bytes.appendLittleEndian(value)
            case .string(let value): bytes.append(contentsOf: value.utf8)
            case .bytes(let value), .unknown(_, let value): bytes = value
            }
            return bytes
        }

        /// Decodes `raw` for `type`; nil when the bytes do not fit the type.
        init?(type: UInt8, raw: [UInt8]) {
            let value: Value? = switch type {
            case 0x04: UInt32(littleEndianBytes: raw).map(Value.uint32)
            case 0x05: UInt64(littleEndianBytes: raw).map(Value.uint64)
            case 0x08: raw == [0] || raw == [1] ? .bool(raw == [1]) : nil
            case 0x0C: Int32(littleEndianBytes: raw).map(Value.int32)
            case 0x0D: Int64(littleEndianBytes: raw).map(Value.int64)
            case 0x18: String(validating: raw, as: UTF8.self).map(Value.string)
            case 0x42: .bytes(raw)
            default: .unknown(type: type, raw: raw)
            }
            guard let value else { return nil }
            self = value
        }

        /// Equal when the same type writes the same bytes: strings compare by UTF-8, not canonical equivalence.
        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.typeCode == rhs.typeCode && lhs.encoded == rhs.encoded
        }
    }

    /// One key/value pair.
    public struct Item: Sendable, Equatable {
        public let key: String
        public let value: Value

        /// Creates an item.
        public init(key: String, value: Value) {
            self.key = key
            self.value = value
        }

        /// Equal when key and value have the same bytes (no Unicode canonical equivalence on the key).
        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.key.utf8.elementsEqual(rhs.key.utf8) && lhs.value == rhs.value
        }
    }

    /// The version KeePass writes (§1.2: 0x0100).
    public static let currentVersion: UInt16 = 0x0100
    /// The only critical (high) version byte this library reads.
    static let supportedCriticalByte: UInt16 = 0x01
    static let terminator: UInt8 = 0x00
    /// Type bytes decoded by `Value` (§1.2); any other non-zero type is `unknown`.
    static let knownTypeCodes: Set<UInt8> = [0x04, 0x05, 0x08, 0x0C, 0x0D, 0x18, 0x42]

    /// Version as read; the low byte is kept so that a higher minor writes back unchanged.
    public let version: UInt16
    /// Items in file order (§1.2: order is arbitrary, so it is preserved rather than sorted).
    public let items: [Item]

    /// Builds a dictionary; refuses duplicate keys and an unsupported critical version.
    public init(version: UInt16 = currentVersion, items: [Item]) throws(VariantDictionaryError) {
        guard version >> 8 == Self.supportedCriticalByte else { throw .unsupportedVersion(version) }
        // Keys compare by UTF-8 bytes: Swift `String ==` would merge canonically equal but byte-distinct keys.
        var keys = Set<[UInt8]>()
        for item in items {
            guard keys.insert(Array(item.key.utf8)).inserted else { throw .duplicateKey(item.key) }
            // An `unknown` value must carry a type that really is unknown, or it would be written as the terminator
            // or as a known type with bytes that do not fit it.
            if case .unknown(let type, _) = item.value, type == Self.terminator || Self.knownTypeCodes.contains(type) {
                throw .invalidValue(key: item.key)
            }
        }
        self.version = version
        self.items = items
    }

    /// Parses a whole dictionary: version, items, terminator, and nothing after it.
    public init<Bytes: RandomAccessCollection<UInt8>>(bytes: Bytes) throws(VariantDictionaryError) where Bytes.Index == Int {
        var reader = ByteReader(bytes)
        guard let version = reader.read(UInt16.self) else { throw .truncated }
        guard version >> 8 == Self.supportedCriticalByte else { throw .unsupportedVersion(version) }
        var items: [Item] = []
        while true {
            guard let type = reader.read(UInt8.self) else { throw .truncated }
            if type == Self.terminator { break }
            let keyBytes = try Self.readSized(&reader)
            guard let key = String(validating: keyBytes, as: UTF8.self) else { throw .invalidKey }
            let raw = try Self.readSized(&reader)
            guard let value = Value(type: type, raw: raw) else { throw .invalidValue(key: key) }
            items.append(Item(key: key, value: value))
        }
        guard reader.remaining == 0 else { throw .trailingBytes }
        try self.init(version: version, items: items)
    }

    /// Reads `Int32 length ‖ bytes`, checking the length before allocating.
    private static func readSized<Bytes>(_ reader: inout ByteReader<Bytes>) throws(VariantDictionaryError) -> [UInt8] {
        guard let length = reader.read(Int32.self) else { throw .truncated }
        guard length >= 0 else { throw .negativeLength }
        guard let bytes = reader.readBytes(Int(length)) else { throw .truncated }
        return bytes
    }

    /// The value whose key has exactly the UTF-8 bytes of `key`, or nil.
    public subscript(key: String) -> Value? {
        items.first { $0.key.utf8.elementsEqual(key.utf8) }?.value
    }

    /// Items whose type this library does not know: kept and written back, reported so the caller can warn.
    public var unknownItems: [Item] {
        items.filter { if case .unknown = $0.value { true } else { false } }
    }

    /// The dictionary in file layout (§1.2); byte-exact for a dictionary that was read.
    public func serialized() -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.appendLittleEndian(version)
        for item in items {
            let key = Array(item.key.utf8)
            let value = item.value.encoded
            bytes.append(item.value.typeCode)
            bytes.appendLittleEndian(Int32(truncatingIfNeeded: key.count))
            bytes += key
            bytes.appendLittleEndian(Int32(truncatingIfNeeded: value.count))
            bytes += value
        }
        bytes.append(Self.terminator)
        return bytes
    }
}
