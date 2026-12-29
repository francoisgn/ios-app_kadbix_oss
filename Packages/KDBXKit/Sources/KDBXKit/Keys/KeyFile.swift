// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Why bytes are not a usable key file. Every malformed key file is an error, never a silent fallback to hashing or
/// to an empty secret (docs/agents/LESSONS.md K13).
public enum KeyFileError: Error, Equatable, Sendable {
    /// The file has no bytes.
    case empty
    /// The file is larger than `KeyFile.maximumByteCount` (docs/specs/KDBX-NOTES.md G3).
    case tooLarge(byteCount: Int)
    /// The file could not be read.
    case unreadable
    /// A document with a DTD (`<!DOCTYPE`) has a `KeyFile` element: refused, the DTD is never parsed.
    case dtdNotAllowed
    /// A document with a `KeyFile` element has a processing instruction other than the leading XML declaration:
    /// refused, never parsed (the Linux `XMLParser` crashes on `<?pi?>`; KDBX-NOTES G3).
    case processingInstructionNotAllowed
    /// The root element is `KeyFile` but the document is not well-formed XML (or not UTF-8).
    case malformedXML
    /// `Meta/Version` or `Key/Data` appears more than once, so the key would be ambiguous.
    case duplicateElement(String)
    /// The `KeyFile` document has no `Meta/Version`.
    case missingVersion
    /// `Meta/Version` is not `1.x` or `2.x` (major.minor, decimal digits).
    case unsupportedVersion(String)
    /// The `KeyFile` document has no `Key/Data`.
    case missingKeyData
    /// `Key/Data` is not Base64 (v1) or hexadecimal (v2) of exactly 32 bytes.
    case invalidKeyData
    /// A version 2 `Data` element has no `Hash` attribute.
    case missingHash
    /// The `Hash` attribute is not exactly 8 hexadecimal digits.
    case invalidHash
    /// The `Hash` attribute does not match the key: the file is damaged.
    case hashMismatch
}

/// A key file and the 32-byte key it contributes to the composite key (docs/specs/README.md §1.2 and §1.3).
///
/// Forms, in the order of https://keepass.info/help/base/keys.html: XML (gap G3 of docs/specs/KDBX-NOTES.md, layout
/// in docs/specs/derived/KEEFORGE-132966f.md §G3.2), exactly 32 bytes, exactly 64 hexadecimal characters, and any
/// other file, hashed with SHA-256. The XML form is tried first; a 32- or 64-byte file can never be a complete
/// `KeyFile` document, so the order does not change the result for files KeePass accepts (§G3.1).
public struct KeyFile: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// Which form of keys.html the file was read as.
    public enum Format: Sendable, Equatable {
        /// XML key file version 1.x: `Data` holds Base64 of the key.
        case xmlV1
        /// XML key file version 2.x: `Data` holds hexadecimal of the key, checked against `Hash`.
        case xmlV2
        /// Exactly 32 bytes, used as the key.
        case binary32
        /// Exactly 64 hexadecimal characters, decoded to the key.
        case hex64
        /// Any other file: the key is SHA-256 of all its bytes.
        case hashed
    }

    /// Largest key file accepted, 32 MiB (docs/specs/KDBX-NOTES.md G3): keys.html sets no limit for hashed files;
    /// this bounds the memory of unlock (AutoFill, docs/agents/LESSONS.md K1) while leaving room for a photo or a
    /// document used as a key file.
    public static let maximumByteCount = 32 * 1024 * 1024

    /// The form the file was read as.
    public let format: Format
    /// The 32-byte key-file component of the composite key, wiped when the last copy of this value goes.
    let secret: SecretBytes
    /// The 32-byte key-file component of the composite key.
    var key: [UInt8] { secret.bytes }

    /// Reads a key file from its bytes.
    public init(bytes: [UInt8]) throws(KeyFileError) {
        guard !bytes.isEmpty else { throw .empty }
        guard bytes.count <= Self.maximumByteCount else { throw .tooLarge(byteCount: bytes.count) }

        let key: [UInt8]
        if case let .keyFile(version, data, hash) = try KeyFileXMLScan.scan(bytes) {
            (format, key) = try Self.decodeXML(version: version, data: data, hash: hash)
        } else if bytes.count == 32 {
            (format, key) = (.binary32, bytes)
        } else if bytes.count == 64, let decoded = Self.decodeHex(bytes) {
            (format, key) = (.hex64, decoded)
        } else {
            (format, key) = (.hashed, PlatformCrypto.sha256(bytes))
        }
        secret = SecretBytes(key)
    }

    /// Reads a key file from disk; its size is checked before it is loaded.
    public init(contentsOf url: URL) throws(KeyFileError) {
        let size: Int
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        } catch {
            throw .unreadable
        }
        guard size <= Self.maximumByteCount else { throw .tooLarge(byteCount: size) }
        var data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw .unreadable
        }
        var bytes = [UInt8](data)
        // The file's bytes are key material (a 32-byte or hex key file is the key itself): wiped once read.
        defer {
            data.resetBytes(in: 0..<data.count)
            PlatformCrypto.zeroize(&bytes)
        }
        try self.init(bytes: bytes)
    }

    /// Shows the format only: the key is never printed or logged (AGENTS.md §3.8).
    public var description: String { "KeyFile(format: \(format))" }
    /// Same as `description`.
    public var debugDescription: String { description }
    /// No children, so `dump` and debuggers that use the mirror do not show the key.
    public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }

    /// The XML forms (KDBX-NOTES G3): the major version selects Base64 (1) or hexadecimal with a hash (2).
    private static func decodeXML(
        version: String?, data: String?, hash: String?
    ) throws(KeyFileError) -> (Format, [UInt8]) {
        guard let rawVersion = version else { throw .missingVersion }
        // Surrounding XML whitespace is layout (a pretty-printed or hand-edited file), not part of the version.
        let version = trimXMLWhitespace(rawVersion)
        let major = try majorVersion(version)
        guard let data else { throw .missingKeyData }
        switch major {
        case 1: return (.xmlV1, try decodeV1(data: data))
        case 2: return (.xmlV2, try decodeV2(data: data, hash: hash))
        default: throw .unsupportedVersion(version)
        }
    }

    /// §G3.2: v1 Data is Base64 with surrounding whitespace trimmed; strict alphabet, exactly 32 bytes.
    private static func decodeV1(data: String) throws(KeyFileError) -> [UInt8] {
        guard var decoded = Data(base64Encoded: trimXMLWhitespace(data)) else { throw .invalidKeyData }
        defer { decoded.resetBytes(in: 0..<decoded.count) }
        guard decoded.count == 32 else { throw .invalidKeyData }
        return [UInt8](decoded)
    }

    /// §G3.2: every whitespace character inside Data is removed, then exactly 64 hex digits; `Hash` is the first
    /// 4 bytes of SHA-256 of the key as 8 hex digits, required (K13).
    private static func decodeV2(data: String, hash: String?) throws(KeyFileError) -> [UInt8] {
        // Reserved for the whole text: `filter` would grow, and move, an array that holds the key's digits.
        var digits = [UInt8]()
        digits.reserveCapacity(data.utf8.count)
        for byte in data.utf8 where !XMLText.isWhitespace(byte) { digits.appendReserved(byte) }
        defer { PlatformCrypto.zeroize(&digits) }
        guard digits.count == 64, var key = decodeHex(digits) else { throw .invalidKeyData }
        guard let hash else {
            PlatformCrypto.zeroize(&key)
            throw .missingHash
        }
        guard hash.utf8.count == 8, let expected = decodeHex(Array(hash.utf8)) else {
            PlatformCrypto.zeroize(&key)
            throw .invalidHash
        }
        guard PlatformCrypto.constantTimeEqual(Array(PlatformCrypto.sha256(key).prefix(4)), expected) else {
            PlatformCrypto.zeroize(&key)
            throw .hashMismatch
        }
        return key
    }

    /// The major number of `major.minor`, both runs of decimal digits (KeePass writes "1.00" and "2.0").
    private static func majorVersion(_ version: String) throws(KeyFileError) -> Int {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2,
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (0x30...0x39).contains($0) } }),
              let major = Int(parts[0])
        else { throw .unsupportedVersion(version) }
        return major
    }

    /// `text` without leading and trailing XML whitespace (XML 1.0 §2.3 `S`).
    private static func trimXMLWhitespace(_ text: String) -> String {
        func isXMLWhitespace(_ scalar: Unicode.Scalar) -> Bool {
            scalar.isASCII && XMLText.isWhitespace(UInt8(scalar.value))
        }
        return String(String.UnicodeScalarView(text.unicodeScalars.drop(while: isXMLWhitespace)
            .reversed().drop(while: isXMLWhitespace).reversed()))
    }

    /// Strict hexadecimal: only `0-9 a-f A-F`, an even count (keys.html; no sign or prefix, F-L4 of the audit).
    private static func decodeHex(_ text: [UInt8]) -> [UInt8]? {
        guard text.count.isMultiple(of: 2) else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(text.count / 2)
        var index = 0
        while index < text.count {
            guard let high = hexValue(text[index]), let low = hexValue(text[index + 1]) else { return nil }
            bytes.append(high << 4 | low)
            index += 2
        }
        return bytes
    }

    private static func hexValue(_ digit: UInt8) -> UInt8? {
        switch digit {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): digit - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): digit - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): digit - UInt8(ascii: "A") + 10
        default: nil
        }
    }
}
