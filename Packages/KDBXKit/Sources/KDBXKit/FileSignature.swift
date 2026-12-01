// SPDX-License-Identifier: MPL-2.0

/// KDBX format version, read from the file preamble.
public struct FormatVersion: Sendable, Hashable, Comparable, CustomStringConvertible {
    public let major: UInt16
    public let minor: UInt16

    public init(major: UInt16, minor: UInt16) {
        self.major = major
        self.minor = minor
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor) < (rhs.major, rhs.minor)
    }

    public var description: String { "\(major).\(minor)" }
}

/// Why a byte sequence is not an openable KDBX file.
public enum FileSignatureError: Error, Equatable, Sendable {
    /// Fewer than the 12 bytes of the preamble.
    case truncated
    /// The first signature is not KeePass's.
    case notKeePass
    /// A KeePass 1.x `.kdb` file: a different format, not supported.
    case legacyKDB
    /// A KDBX major version this library does not know how to read.
    case unsupportedVersion(FormatVersion)
}

/// The 12-byte preamble of every KDBX file: two signatures and the format version.
///
/// Layout (little-endian): `UInt32 sig1 = 0x9AA2D903`, `UInt32 sig2 = 0xB54BFB67` (0xB54BFB65 for KeePass 1.x),
/// `UInt16 minor`, `UInt16 major`. Source: docs/specs/README.md §Preamble.
public struct FileSignature: Sendable, Equatable {
    public static let byteCount = 12
    static let signature1: UInt32 = 0x9AA2_D903
    static let signature2KDBX: UInt32 = 0xB54B_FB67
    static let signature2KDB: UInt32 = 0xB54B_FB65
    /// Major versions this library reads: 3 (KDBX 3.1) and 4 (KDBX 4.0, 4.1 and later minors).
    static let supportedMajors: ClosedRange<UInt16> = 3...4

    public let version: FormatVersion

    /// Parses the preamble from the first bytes of a file; extra bytes are ignored.
    public init(bytes: some Collection<UInt8>) throws(FileSignatureError) {
        let head = Array(bytes.prefix(Self.byteCount))
        guard head.count == Self.byteCount else { throw .truncated }
        guard Self.uint32(head, at: 0) == Self.signature1 else { throw .notKeePass }
        switch Self.uint32(head, at: 4) {
        case Self.signature2KDBX: break
        case Self.signature2KDB: throw .legacyKDB
        default: throw .notKeePass
        }
        let version = FormatVersion(major: Self.uint16(head, at: 10), minor: Self.uint16(head, at: 8))
        guard Self.supportedMajors.contains(version.major) else { throw .unsupportedVersion(version) }
        self.version = version
    }

    private static func uint32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[offset + $1]) << (8 * $1) }
    }

    private static func uint16(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }
}
