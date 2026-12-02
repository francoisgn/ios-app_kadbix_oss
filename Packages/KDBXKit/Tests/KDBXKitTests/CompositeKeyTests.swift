// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Composite key R = SHA-256(SHA-256(UTF-8 password) ‖ key-file key), each component optional, in that order
/// (docs/specs/README.md §1.2, https://keepass.info/help/kb/kdbx.html).
///
/// Expected values are data in Fixtures/vectors/composite-key.json, computed outside Kadbix with Python's `hashlib`
/// from the fixture password of the MANIFEST.md files and the keys of the fixture key files. They are regression
/// values: KDBXFileTests (LOT-008) proves end-to-end that R opens the pykeepass 4.0 files, KDBX3FileTests (LOT-018)
/// the KeePassXC 3.1 files.
@Suite("Composite key")
struct CompositeKeyTests {
    private typealias Backend = PlatformCrypto

    /// The fixture password (MANIFEST.md), read from the vectors file.
    static func password() throws -> String {
        try CompositeKeyVectors.text("fixture-password")
    }

    static func keyFile(_ path: String) throws -> KeyFile {
        try KeyFile(contentsOf: KeyFileTests.fixture(path))
    }

    @Test("Neither a password nor a key file: typed error")
    func noComponent() {
        #expect(throws: CompositeKeyError.noComponent) { try CompositeKey(password: nil, keyFile: nil) }
    }

    @Test("Password only: SHA-256(SHA-256(UTF-8 password))")
    func passwordOnly() throws {
        let key = try CompositeKey(password: Self.password(), keyFile: nil)
        #expect(key.rawKey == (try CompositeKeyVectors.hex("r-password-only")))
    }

    @Test("Key file only (keepassxc-2.7.6/keyfile-only.keyx): SHA-256(key)")
    func keyFileOnly() throws {
        let key = try CompositeKey(password: nil, keyFile: Self.keyFile("keepassxc-2.7.6/keyfile-only.keyx"))
        #expect(key.rawKey == (try CompositeKeyVectors.hex("r-keyfile-only")))
    }

    @Test("Password and XML key file (keepassxc-2.7.6/password-and-keyfile): opens its file in KDBX3FileTests")
    func passwordAndXMLKeyFile() throws {
        let key = try CompositeKey(password: Self.password(), keyFile: Self.keyFile("keepassxc-2.7.6/password-and-keyfile.keyx"))
        #expect(key.rawKey == (try CompositeKeyVectors.hex("r-password-and-keyx")))
    }

    @Test("Password and raw key file (pykeepass kdbx40-argon2d-chacha20-keyfile): opens its file in KDBXFileTests")
    func passwordAndRawKeyFile() throws {
        let key = try CompositeKey(password: Self.password(), keyFile: Self.keyFile("pykeepass/kdbx40-argon2d-chacha20-keyfile.key"))
        #expect(key.rawKey == (try CompositeKeyVectors.hex("r-password-and-raw")))
    }

    @Test("The password component comes first")
    func order() throws {
        let keyFile = try Self.keyFile("keepassxc-2.7.6/password-and-keyfile.keyx")
        let key = try CompositeKey(password: Self.password(), keyFile: keyFile)
        let passwordHash = Backend.sha256(Array(utf8: try Self.password()))
        #expect(key.rawKey == Backend.sha256(passwordHash + keyFile.key))
        #expect(key.rawKey != Backend.sha256(keyFile.key + passwordHash))
    }

    @Test("An empty password is a component, distinct from no password (K11)")
    func emptyPasswordIsAComponent() throws {
        let emptyOnly = try CompositeKey(password: "", keyFile: nil)
        #expect(emptyOnly.rawKey == (try CompositeKeyVectors.hex("r-empty-password")))

        let keyFile = try Self.keyFile("keepassxc-2.7.6/keyfile-only.keyx")
        let withEmpty = try CompositeKey(password: "", keyFile: keyFile)
        let withoutPassword = try CompositeKey(password: nil, keyFile: keyFile)
        #expect(withEmpty.rawKey == Backend.sha256(Backend.sha256([]) + keyFile.key))
        #expect(withEmpty.rawKey != withoutPassword.rawKey)
    }

    @Test("Descriptions and mirrors never show key material (AGENTS.md §3.8)")
    func noKeyInDescriptions() throws {
        let keyFile = try Self.keyFile("keepassxc-2.7.6/password-and-keyfile.keyx")
        let key = try CompositeKey(password: Self.password(), keyFile: keyFile)
        let secrets = [keyFile.key, key.rawKey].flatMap { bytes in
            [bytes.map { String(format: "%02x", $0) }.joined(), "\(bytes.first ?? 0), \(bytes.dropFirst().first ?? 0)"]
        }
        for value in [keyFile as Any, key as Any] {
            var dumped = ""
            dump(value, to: &dumped)
            for text in [String(describing: value), String(reflecting: value), dumped] {
                #expect(!secrets.contains { text.contains($0) }, "\(type(of: value)) shows its key")
            }
            // `dump` prints one byte per line, so it is checked for the stored properties' labels instead.
            #expect(!dumped.contains("key:") && !dumped.contains("rawKey"), "\(type(of: value)) mirrors its key")
        }
        #expect(String(describing: keyFile) == "KeyFile(format: xmlV2)")
    }

    @Test("The password is hashed as its UTF-8 bytes, without Unicode normalisation")
    func utf8WithoutNormalisation() throws {
        let composed = try CompositeKey(password: "caf\u{E9}", keyFile: nil)
        let decomposed = try CompositeKey(password: "cafe\u{301}", keyFile: nil)
        #expect(composed.rawKey == Backend.sha256(Backend.sha256([0x63, 0x61, 0x66, 0xC3, 0xA9])))
        #expect(decomposed.rawKey == Backend.sha256(Backend.sha256([0x63, 0x61, 0x66, 0x65, 0xCC, 0x81])))
        #expect(composed.rawKey != decomposed.rawKey)
    }
}

/// The entries of Fixtures/vectors/composite-key.json, by `id`.
enum CompositeKeyVectors {
    private static func vector(_ id: String) throws -> TestVector {
        try #require(TestVectors.load("composite-key").first { $0.string("id") == id }, "no vector \(id)")
    }

    /// The `hex` field of vector `id`, decoded; refuses a value that is not 32 bytes of hex.
    static func hex(_ id: String) throws -> [UInt8] {
        let vector = try vector(id)
        let bytes = vector.hex("hex")
        try #require(bytes.count == 32 && vector.string("hex").count == 64, "vector \(id) is not 32 bytes of hex")
        return bytes
    }

    /// The `text` field of vector `id`.
    static func text(_ id: String) throws -> String {
        let text = try vector(id).string("text")
        try #require(!text.isEmpty, "vector \(id) has no text")
        return text
    }
}
