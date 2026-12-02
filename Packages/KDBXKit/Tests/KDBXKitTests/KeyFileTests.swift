// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Key files: the four forms of https://keepass.info/help/base/keys.html (docs/specs/README.md §1.3) and the XML
/// layout of gap G3 (docs/specs/KDBX-NOTES.md, fact in docs/specs/derived/KEEFORGE-132966f.md §G3), parsed strictly
/// (docs/agents/LESSONS.md K13). Expected fixture key material is data in Fixtures/vectors/composite-key.json.
@Suite("Key files")
struct KeyFileTests {
    private typealias Backend = PlatformCrypto

    static func fixture(_ path: String) throws -> URL {
        try #require(Bundle.module.url(forResource: "Fixtures/\(path)", withExtension: nil))
    }

    /// Synthetic key for the synthetic files (a formula, not key material).
    static let syntheticKey = [UInt8](0..<32).map { $0 &* 11 &+ 5 }

    /// Uppercase hexadecimal of `bytes`.
    static func hexString(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined()
    }

    /// The synthetic key in groups of 8 hex digits.
    static var syntheticGroups: [String] {
        let hex = Array(hexString(syntheticKey))
        return stride(from: 0, to: hex.count, by: 8).map { String(hex[$0..<$0 + 8]) }
    }

    /// The synthetic key laid out as KeePass writes v2.0 Data (§G3.2): uppercase groups of 8, a line break after 16 bytes.
    static var syntheticData: String {
        syntheticGroups[0..<4].joined(separator: " ") + "\n            " + syntheticGroups[4...].joined(separator: " ")
    }

    /// `Hash` of the synthetic key: first 4 bytes of its SHA-256, uppercase (§G3.2). The rule itself is checked
    /// independently by the KeePassXC fixtures above, whose Hash attributes were written by KeePassXC.
    static var syntheticHash: String {
        hexString(Array(Backend.sha256(syntheticKey).prefix(4)))
    }

    /// An XML v2.0 key file around `data` and `hashAttribute` (the whole attribute text, or nothing).
    static func xmlV2(data: String = syntheticData, hashAttribute: String? = syntheticHash, version: String = "2.0") -> [UInt8] {
        let hash = hashAttribute.map { " Hash=\"\($0)\"" } ?? ""
        return Array(utf8: """
            <?xml version="1.0" encoding="UTF-8"?>
            <KeyFile>
                <Meta>
                    <Version>\(version)</Version>
                </Meta>
                <Key>
                    <Data\(hash)>\(data)</Data>
                </Key>
            </KeyFile>
            """)
    }

    // MARK: Fixtures written by reference applications (black box, ADR 0002)

    @Test("KeePassXC 2.7.6 keyfile-only.keyx: XML v2.0, Hash checked, key as written in Data")
    func keePassXCKeyFileOnly() throws {
        let keyFile = try KeyFile(contentsOf: Self.fixture("keepassxc-2.7.6/keyfile-only.keyx"))
        #expect(keyFile.format == .xmlV2)
        #expect(keyFile.key == (try CompositeKeyVectors.hex("keyfile-only-key")))
    }

    @Test("KeePassXC 2.7.6 password-and-keyfile.keyx: XML v2.0, Hash checked, key as written in Data")
    func keePassXCPasswordAndKeyFile() throws {
        let keyFile = try KeyFile(contentsOf: Self.fixture("keepassxc-2.7.6/password-and-keyfile.keyx"))
        #expect(keyFile.format == .xmlV2)
        #expect(keyFile.key == (try CompositeKeyVectors.hex("password-and-keyfile-key")))
    }

    @Test("pykeepass raw 32-byte key file: the bytes are the key (SHA-256 of MANIFEST.md)")
    func pykeepassRaw32() throws {
        let url = try Self.fixture("pykeepass/kdbx40-argon2d-chacha20-keyfile.key")
        let bytes = try [UInt8](Data(contentsOf: url))
        #expect(Backend.sha256(bytes) == (try CompositeKeyVectors.hex("pykeepass-raw-key-sha256")))
        let keyFile = try KeyFile(contentsOf: url)
        #expect(keyFile.format == .binary32)
        #expect(keyFile.key == bytes)
    }

    // MARK: 32 bytes, 64 hex, hashed (keys.html)

    @Test("64 hex digits, either case, decode to the 32-byte key")
    func hex64() throws {
        let hex = Self.hexString(Self.syntheticKey)
        for text in [hex, hex.lowercased()] {
            let keyFile = try KeyFile(bytes: Array(utf8: text))
            #expect(keyFile.format == .hex64)
            #expect(keyFile.key == Self.syntheticKey)
        }
    }

    @Test("64 characters that are not all hex digits are hashed, never half-decoded (F-L4)", arguments: [
        "+" + String(repeating: "a", count: 63), "-0" + String(repeating: "a", count: 62),
        String(repeating: "a", count: 63) + "g", String(repeating: "a", count: 31) + " " + String(repeating: "a", count: 32)
    ])
    func notHex64(text: String) throws {
        let bytes = Array(utf8: text)
        let keyFile = try KeyFile(bytes: bytes)
        #expect(keyFile.format == .hashed)
        #expect(keyFile.key == Backend.sha256(bytes))
    }

    @Test("64 hex digits plus a line break are not the hex form (exactly 64, one line): hashed")
    func hex64WithNewline() throws {
        let bytes = Array(utf8: Self.hexString(Self.syntheticKey) + "\n")
        let keyFile = try KeyFile(bytes: bytes)
        #expect(keyFile.format == .hashed)
        #expect(keyFile.key == Backend.sha256(bytes))
    }

    @Test("Any other file is SHA-256 of all its bytes", arguments: [1, 31, 33, 63, 65, 4096])
    func hashedArbitraryFile(count: Int) throws {
        let bytes = [UInt8]((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 1) })
        let keyFile = try KeyFile(bytes: bytes)
        #expect(keyFile.format == .hashed)
        #expect(keyFile.key == Backend.sha256(bytes))
    }

    @Test("Well-formed XML whose root is not KeyFile is an arbitrary file: hashed")
    func otherXMLIsHashed() throws {
        let bytes = Array(utf8: "<?xml version=\"1.0\"?><Notes><Note>not a key file</Note></Notes>")
        let keyFile = try KeyFile(bytes: bytes)
        #expect(keyFile.format == .hashed)
        #expect(keyFile.key == Backend.sha256(bytes))
    }

    @Test("A DTD document with a KeyFile root element: typed error, the DTD is never parsed (no entity expansion)")
    func doctypeKeyFileRefused() {
        let bytes = Array(utf8: """
            <?xml version="1.0"?><!DOCTYPE KeyFile [<!ENTITY a "aaaa">]>
            <KeyFile><Meta><Version>2.0</Version></Meta><Key><Data Hash="00000000">&a;</Data></Key></KeyFile>
            """)
        #expect(throws: KeyFileError.dtdNotAllowed) { try KeyFile(bytes: bytes) }
    }

    @Test("Any other DTD document is an arbitrary file: hashed, never parsed")
    func doctypeOtherIsHashed() throws {
        let bytes = Array(utf8: """
            <?xml version="1.0"?><!DOCTYPE Notes [<!ENTITY a "aaaa">]>
            <Notes><Note>&a;</Note></Notes>
            """)
        let keyFile = try KeyFile(bytes: bytes)
        #expect(keyFile.format == .hashed)
        #expect(keyFile.key == Backend.sha256(bytes))
    }

    @Test("A parse error before any root element (truncated prolog) is an arbitrary file: hashed (KDBX-NOTES G3)",
          arguments: [
            "<?xml version=\"1.0\"", "<?xml version=\"1.0\"?>\n<!-- unterminated", "<",
            "<?xml version=\"1.0\"?>\n< KeyFile></KeyFile>"
          ])
    func parseErrorBeforeRootIsHashed(text: String) throws {
        let bytes = Array(utf8: text)
        let keyFile = try KeyFile(bytes: bytes)
        #expect(keyFile.format == .hashed)
        #expect(keyFile.key == Backend.sha256(bytes))
    }

    // MARK: XML v2.0

    /// Ways to lay out the 64 hex digits of `Data`; all must give the same key.
    enum DataLayout: String, CaseIterable, Sendable {
        case oneLine, lowercaseGroups, tabsAndCRLF, keePass

        var data: String {
            let groups = KeyFileTests.syntheticGroups
            switch self {
            case .oneLine: return groups.joined()
            case .lowercaseGroups: return groups.joined(separator: " ").lowercased()
            case .tabsAndCRLF:
                return "\n\t" + groups[0] + "\t" + groups[1] + "\r\n" + groups[2] + " " + groups[3] + "\n\n"
                    + groups[4...].joined(separator: " ") + "\n"
            case .keePass: return KeyFileTests.syntheticData
            }
        }
    }

    @Test("XML v2.0: whitespace inside Data is removed, hex and Hash in either case", arguments: DataLayout.allCases)
    func xmlV2Whitespace(layout: DataLayout) throws {
        for hash in [Self.syntheticHash, Self.syntheticHash.lowercased()] {
            let keyFile = try KeyFile(bytes: Self.xmlV2(data: layout.data, hashAttribute: hash))
            #expect(keyFile.format == .xmlV2)
            #expect(keyFile.key == Self.syntheticKey)
        }
    }

    @Test("XML v2.0 accepts comments, CDATA, a byte-order mark and minor versions 2.x")
    func xmlV2Tolerated() throws {
        let withComment = Array(utf8: """
            <?xml version="1.0" encoding="UTF-8"?>
            <!-- printed backup -->
            <KeyFile><Meta><Version>2.0</Version></Meta><!-- key below -->
            <Key><Data Hash="\(Self.syntheticHash)">\(Self.syntheticData)</Data></Key></KeyFile>
            """)
        #expect(try KeyFile(bytes: withComment).key == Self.syntheticKey)
        let groups = Self.syntheticGroups
        let cdata = groups[0..<2].joined(separator: " ") + " <![CDATA[" + groups[2..<5].joined(separator: " ") + "]]> "
            + groups[5...].joined(separator: " ")
        #expect(try KeyFile(bytes: Self.xmlV2(data: cdata)).key == Self.syntheticKey)
        let withBOM: [UInt8] = [0xEF, 0xBB, 0xBF] + Self.xmlV2()
        #expect(try KeyFile(bytes: withBOM).key == Self.syntheticKey)
        #expect(try KeyFile(bytes: Self.xmlV2(version: "2.1")).format == .xmlV2)
    }

    @Test("XML v2.0 with a Hash that does not match the key: typed error, no fallback")
    func xmlV2HashMismatch() {
        let hash = Self.syntheticHash
        let wrong = String(hash.dropLast()) + (hash.last == "0" ? "1" : "0")
        #expect(throws: KeyFileError.hashMismatch) { try KeyFile(bytes: Self.xmlV2(hashAttribute: wrong)) }
    }

    @Test("XML v2.0 without a Hash attribute: typed error (K13)")
    func xmlV2MissingHash() {
        #expect(throws: KeyFileError.missingHash) { try KeyFile(bytes: Self.xmlV2(hashAttribute: nil)) }
    }

    /// Malformed `Hash` attributes derived from the right one.
    enum BadHash: String, CaseIterable, Sendable {
        case empty, sixDigits, tenDigits, nonHexDigit, leadingSpace, plusSign

        var attribute: String {
            let hash = KeyFileTests.syntheticHash
            switch self {
            case .empty: return ""
            case .sixDigits: return String(hash.prefix(6))
            case .tenDigits: return hash + "00"
            case .nonHexDigit: return String(hash.prefix(7)) + "G"
            case .leadingSpace: return " " + hash
            case .plusSign: return "+" + hash.dropFirst()
            }
        }
    }

    @Test("XML v2.0 with a Hash that is not 8 hex digits: typed error, an empty Hash is not a pass (F-L5)",
          arguments: BadHash.allCases)
    func xmlV2InvalidHash(hash: BadHash) {
        #expect(throws: KeyFileError.invalidHash) { try KeyFile(bytes: Self.xmlV2(hashAttribute: hash.attribute)) }
    }

    @Test("XML v2.0 Data that is not exactly 64 hex digits: typed error", arguments: [
        "", "ABCDEF01", String(repeating: "A", count: 62), String(repeating: "A", count: 66),
        String(repeating: "A", count: 63) + "G", "+" + String(repeating: "A", count: 63)
    ])
    func xmlV2InvalidData(data: String) {
        #expect(throws: KeyFileError.invalidKeyData) { try KeyFile(bytes: Self.xmlV2(data: data)) }
    }

}

extension KeyFileTests {
    // MARK: XML v1.0

    @Test("XML v1.0: Data is Base64 of the 32-byte key, surrounding whitespace trimmed", arguments: ["1.00", "1.0"])
    func xmlV1(version: String) throws {
        let base64 = Data(Self.syntheticKey).base64EncodedString()
        let bytes = Array(utf8: """
            <?xml version="1.0" encoding="utf-8"?>
            <KeyFile><Meta><Version>\(version)</Version></Meta><Key><Data>
                \(base64)
            </Data></Key></KeyFile>
            """)
        let keyFile = try KeyFile(bytes: bytes)
        #expect(keyFile.format == .xmlV1)
        #expect(keyFile.key == Self.syntheticKey)
    }

    @Test("XML v1.0 Data that is not Base64 of exactly 32 bytes: typed error", arguments: [
        Data([UInt8](repeating: 7, count: 31)).base64EncodedString(), Data([UInt8](repeating: 7, count: 33)).base64EncodedString(),
        "not base64!", ""
    ])
    func xmlV1InvalidData(data: String) {
        let bytes = Array(utf8: "<KeyFile><Meta><Version>1.00</Version></Meta><Key><Data>\(data)</Data></Key></KeyFile>")
        #expect(throws: KeyFileError.invalidKeyData) { try KeyFile(bytes: bytes) }
    }

    // MARK: Structure errors (no silent fallback, K13)

    @Test("KeyFile without Meta/Version: typed error")
    func missingVersion() {
        let bytes = Array(utf8: "<KeyFile><Key><Data Hash=\"\(Self.syntheticHash)\">\(Self.syntheticData)</Data></Key></KeyFile>")
        #expect(throws: KeyFileError.missingVersion) { try KeyFile(bytes: bytes) }
    }

    @Test("Whitespace around Meta/Version is ignored", arguments: ["\n 2.0\n", "\t2.0 ", " 2.00"])
    func versionWhitespace(version: String) throws {
        let keyFile = try KeyFile(bytes: Self.xmlV2(version: version))
        #expect(keyFile.format == .xmlV2)
        #expect(keyFile.key == Self.syntheticKey)
    }

    @Test("KeyFile with an unknown major version: typed error", arguments: ["3.0", "0.9", "two", "2", "", "2 .0"])
    func unsupportedVersion(version: String) {
        #expect(throws: KeyFileError.unsupportedVersion(version)) { try KeyFile(bytes: Self.xmlV2(version: version)) }
    }

    @Test("KeyFile without Key/Data: typed error, not hashed")
    func missingKeyData() {
        let bytes = Array(utf8: "<KeyFile><Meta><Version>2.0</Version></Meta><Key></Key></KeyFile>")
        #expect(throws: KeyFileError.missingKeyData) { try KeyFile(bytes: bytes) }
    }

    @Test("KeyFile with two Data or two Version elements: typed error (ambiguous key)")
    func duplicateElements() {
        let data = "<Data Hash=\"\(Self.syntheticHash)\">\(Self.syntheticData)</Data>"
        let twoData = Array(utf8: "<KeyFile><Meta><Version>2.0</Version></Meta><Key>\(data)\(data)</Key></KeyFile>")
        #expect(throws: KeyFileError.duplicateElement("Data")) { try KeyFile(bytes: twoData) }
        let twoVersions = Array(utf8: """
            <KeyFile><Meta><Version>2.0</Version><Version>1.0</Version></Meta><Key>\(data)</Key></KeyFile>
            """)
        #expect(throws: KeyFileError.duplicateElement("Version")) { try KeyFile(bytes: twoVersions) }
    }

    @Test("Malformed XML under a KeyFile root: typed error, not hashed", arguments: [
        "<KeyFile><Meta><Version>2.0</Version></Meta><Key><Data Hash=\"00000000\">ABCD</Key></KeyFile>",
        "<?xml version=\"1.0\"?>\n<KeyFile><Meta><Version>2.0</Version></Meta>",
        "<KeyFile><Meta><Version>2.0</Version></Meta><Key><Data Hash=00000000>AB</Data></Key></KeyFile>"
    ])
    func malformedXML(text: String) {
        #expect(throws: KeyFileError.malformedXML) { try KeyFile(bytes: Array(utf8: text)) }
    }
}

extension KeyFileTests {
    // MARK: Size

    @Test("An empty key file is refused, never an empty secret (K13)")
    func emptyFile() {
        #expect(throws: KeyFileError.empty) { try KeyFile(bytes: []) }
    }

    @Test("A key file above the size limit is refused before it is hashed")
    func tooLarge() throws {
        let count = KeyFile.maximumByteCount + 1
        #expect(throws: KeyFileError.tooLarge(byteCount: count)) {
            try KeyFile(bytes: [UInt8](repeating: 0x41, count: count))
        }
        let atLimit = try KeyFile(bytes: [UInt8](repeating: 0x41, count: KeyFile.maximumByteCount))
        #expect(atLimit.format == .hashed)
    }

    @Test("Reading a file above the size limit is refused from its size, without loading it")
    func tooLargeOnDisk() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("kadbix-keyfile-\(UUID().uuidString)")
        #expect(FileManager.default.createFile(atPath: url.path, contents: nil))
        defer { try? FileManager.default.removeItem(at: url) }
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(KeyFile.maximumByteCount) + 1)
        try handle.close()
        #expect(throws: KeyFileError.tooLarge(byteCount: KeyFile.maximumByteCount + 1)) {
            try KeyFile(contentsOf: url)
        }
    }

    @Test("A key file that cannot be read: typed error")
    func unreadable() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("kadbix-missing-\(UUID().uuidString)")
        #expect(throws: KeyFileError.unreadable) { try KeyFile(contentsOf: url) }
    }
}
