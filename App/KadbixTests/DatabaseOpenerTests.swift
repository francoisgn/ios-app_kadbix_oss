// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// The app's model layer on the engine's fixtures: a real file goes through `DatabaseOpener` (the path the unlock
/// screen takes) and comes out as the outline the first screen lists. Expected values come from the engine's vector
/// files (docs/DECISIONS.md tests.vectors), read in place: simulator tests run on the host, so `#filePath` reaches the
/// repository and no fixture is copied into the app.
@Suite("Database opener (app model layer)", .timeLimit(.minutes(1)))
struct DatabaseOpenerTests {
    static let fixtures = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Packages/KDBXKit/Tests/KDBXKitTests/Fixtures")

    /// The records of a vector file (a JSON array of string-valued objects).
    static func vectors(_ name: String) throws -> [[String: String]] {
        let data = try Data(contentsOf: fixtures.appending(path: "vectors/\(name).json"))
        return try JSONDecoder().decode([[String: String]].self, from: data)
    }

    static func password() throws -> String {
        try #require(vectors("composite-key").first { $0["id"] == "fixture-password" }?["text"])
    }

    static func records(_ group: String, writer: String) throws -> [[String: String]] {
        try vectors("xml-model").filter {
            $0["group"] == group && ($0["writers"] ?? "").split(separator: ",").contains(Substring(writer))
        }
    }

    static func fixture(_ path: String) throws -> Data {
        try Data(contentsOf: fixtures.appending(path: path))
    }

    /// Every group path below the root ("" is the root) with its entry titles, from the outline.
    static func titlesByPath(_ outline: DatabaseOutline, path: String = "") -> [String: [String]] {
        var result = [path: outline.entries.map(\.title)]
        for child in outline.groups {
            result.merge(titlesByPath(child, path: path.isEmpty ? child.name : "\(path)/\(child.name)")) { $1 }
        }
        return result
    }

    @Test("A KDBX 4.0 fixture opens to its group tree and entry titles (pykeepass MANIFEST)")
    func opensFixture() throws {
        let outline = try DatabaseOpener.open(
            Self.fixture("pykeepass/kdbx40-argon2d-aes.kdbx"), password: Self.password(), options: DatabaseOpener.options())
        let rootName = try #require(Self.records("root-name", writer: "pykeepass").first?["text"])
        #expect(outline.name == rootName)
        let titles = Self.titlesByPath(outline)
        let paths = try #require(Self.records("groups", writer: "pykeepass").first?["paths"])
        #expect(titles.keys.filter { !$0.isEmpty }.sorted() == paths.split(separator: ";").map(String.init))
        for record in try Self.records("entries", writer: "pykeepass") {
            let expected = (record["titles"] ?? "").split(separator: ";").map(String.init)
            #expect(titles[record["path"] ?? "", default: []].sorted() == expected, "\(record["id"] ?? "")")
        }
    }

    @Test("A wrong password is reported as such, not as damage")
    func wrongPassword() throws {
        let data = try Self.fixture("pykeepass/kdbx40-argon2d-aes.kdbx")
        #expect(throws: DatabaseOpenError.wrongPassword) {
            try DatabaseOpener.open(data, password: Self.password() + "-wrong", options: DatabaseOpener.options())
        }
    }

    @Test("A file that is not a KDBX database is refused as not a database")
    func notADatabase() throws {
        let data = try Self.fixture("vectors/xml-model.json")
        #expect(throws: DatabaseOpenError.notADatabase) {
            try DatabaseOpener.open(data, password: Self.password(), options: DatabaseOpener.options())
        }
    }

    @Test("Argon2 memory above the app's ceiling is refused before deriving (lesson K1)")
    func memoryCeiling() throws {
        let data = try Self.fixture("pykeepass/kdbx40-argon2d-aes.kdbx")
        // The fixture's Argon2 memory is 1 MiB (pykeepass MANIFEST): a 64 KiB device budget is below it.
        let options = DatabaseOpener.options(physicalMemory: 64 * 1024 * DatabaseOpener.argon2MemoryShare)
        #expect(throws: DatabaseOpenError.kdfMemoryAboveLimit) {
            try DatabaseOpener.open(data, password: Self.password(), options: options)
        }
    }

    @Test("Explicit limits: Argon2 ceiling from the device memory, capped at the KDBX maximum; decompression bounded")
    func explicitLimits() {
        let small = DatabaseOpener.options(physicalMemory: 4 << 30)
        #expect(small.argon2MemoryCeilingBytes == (4 << 30) / DatabaseOpener.argon2MemoryShare)
        let huge = DatabaseOpener.options(physicalMemory: 1 << 40)
        #expect(huge.argon2MemoryCeilingBytes == Argon2Parameters.maximumMemoryBytes)
        #expect(small.maximumDecompressedBytes == DatabaseOpener.maximumDecompressedBytes)
        #expect(small.maximumXMLDepth == DatabaseOpener.maximumXMLDepth)
        #expect(DatabaseOpener.maximumXMLDepth == 256)
        #expect(DatabaseOpener.maximumDecompressedBytes < Int(Int32.max))
    }

    @Test("Cancellation stops the open")
    func cancelled() throws {
        let data = try Self.fixture("pykeepass/kdbx40-argon2d-aes.kdbx")
        #expect(throws: DatabaseOpenError.cancelled) {
            try DatabaseOpener.open(data, password: Self.password(), options: DatabaseOpener.options { true })
        }
    }

    @Test("Engine errors map to the message the user needs", arguments: [
        (KDBXError.wrongKeyOrCorrupted, DatabaseOpenError.wrongPassword),
        (.header(.signature(.notKeePass)), .notADatabase),
        (.header(.signature(.truncated)), .notADatabase),
        (.header(.signature(.legacyKDB)), .unsupported),
        (.header(.truncated), .damaged),
        (.header(.missingEndOfHeader), .damaged),
        (.versionNotSupportedYet(FormatVersion(major: 3, minor: 0)), .unsupported),
        (.unknownCipher(UUID()), .unsupported),
        (.kdf(.unknownKDF([0])), .unsupported),
        (.kdf(.argon2(.memoryAboveCeiling(requiredBytes: 2, ceilingBytes: 1))), .kdfMemoryAboveLimit),
        (.decompression(.outputAboveCeiling(1)), .tooLarge),
        (.xml(.depthLimitExceeded(path: "KeePassFile")), .tooLarge),
        (.xml(.elementLimitExceeded(path: "KeePassFile")), .tooLarge),
        (.xml(.textLimitExceeded(path: "KeePassFile")), .tooLarge),
        (.xml(.unknownContentLimitExceeded(path: "KeePassFile")), .tooLarge),
        (.cancelled, .cancelled),
        (.kdf(.cancelled), .cancelled),
        (.decompression(.cancelled), .cancelled),
        (.payloadCorrupted, .damaged),
        (.xml(.doctypeNotAllowed), .damaged),
        (.header(.signature(.unsupportedVersion(FormatVersion(major: 5, minor: 0)))), .unsupported),
        (.header(.variantDictionary(fieldID: 11, .unsupportedVersion(0x0200))), .unsupported),
        (.header(.variantDictionary(fieldID: 11, .trailingBytes)), .damaged),
        (.kdf(.argon2(.unsupportedVersion(0x11))), .unsupported),
        (.kdf(.argon2(.memoryOutOfRange(4096))), .damaged),
        (.kdf(.argon2(.memoryBelowLaneMinimum(memoryKiB: 8, parallelism: 2))), .unsupported),
        (.innerHeader(.unsupportedStreamID(1)), .unsupported),
        (.innerHeader(.truncated), .damaged),
        (.innerStream(.unsupportedStreamID(1)), .unsupported),
        (.innerStream(.backendFailure), .damaged),
        (.blockStream(.cancelled), .cancelled),
        (.blockStream(.authenticationFailed(blockIndex: 0)), .damaged),
        (.hashedBlockStream(.cancelled), .cancelled),
        (.xml(.attachment(path: "KeePassFile/Meta/Binaries/Binary", .outputAboveCeiling(1))), .tooLarge),
        (.xml(.attachment(path: "KeePassFile/Meta/Binaries/Binary", .corrupted)), .damaged),
        (.headerHashMismatch, .damaged)
    ])
    func mapping(error: KDBXError, expected: DatabaseOpenError) {
        #expect(DatabaseOpenError(error) == expected)
    }

    @Test("Too large: the limit is named, in both languages, for the file and for its decompressed content (#348)")
    func tooLargeMessage() throws {
        let limit = DatabaseOpener.maximumFileBytes >> 20
        let message = DatabaseOpenError.tooLarge.message
        let french = try SaveMessageTests.french(message)
        #expect(String(localized: message).contains("\(limit)"))
        #expect(String(format: message.key, limit).contains("\(limit) MiB"), "\(message.key)")
        #expect(String(format: french, limit).contains("\(limit) Mio"), "\(french)")
        #expect(message.key.contains("content once decompressed") && french.contains("contenu décompressé"))
    }
}
