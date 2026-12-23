// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The round-trip gate without the other apps (LOT-015, docs/lots/LOT-015-round-trip.md), on the fixed files of
/// Fixtures/roundtrip (MANIFEST.md), made and checked by `gate.py` with KeePassXC 2.7.10:
/// - `k-…`: written by Kadbix, read by KeePassXC with the same records (`k-….json`);
/// - `x-…`: the same file edited and saved by KeePassXC; `x-….json`: its records, equal to KeePassXC's own export.
/// "Equal": but for the differences `gate.py` accepts, each with its reason.
/// The writer is held to what KeePassXC read: today's scenario must give the same records and the same XML.
/// A failure here after a change of the writer, the reader or the edits means: run `gate.py` again before anything else.
@Suite("Round trip with KeePassXC 2.7.10: fixed files", .timeLimit(.minutes(5)))
struct RoundTripFixtureTests {
    /// Every KDF × cipher once, both versions, every key type, and the special vaults.
    /// The list is a file so that `gate.py --update` makes the same ones.
    static let names = (try? String(contentsOf: KeyFileTests.fixture("roundtrip/names.txt"), encoding: .utf8))?
        .split(separator: "\n").map(String.init) ?? []

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: KeyFileTests.fixture("roundtrip/\(name).kdbx"))
    }

    static func open(_ name: String) throws -> Database {
        try KDBXDatabase.open(data(name), key: RoundTripCase.KeyType.of(name).key())
    }

    static func expected(_ name: String) throws -> [String: String] {
        try JSONDecoder().decode([String: String].self, from: Data(contentsOf: KeyFileTests.fixture("roundtrip/\(name).json")))
    }

    /// The paths where the two differ, with both values: an empty list is equality, a failure names the path. Compared
    /// as UTF-8 bytes: `String ==` takes a composed and a decomposed letter as equal.
    static func differences(_ found: [String: String], _ expected: [String: String]) -> [String] {
        Set(found.keys).union(expected.keys).sorted()
            .filter { found[$0].map { Array($0.utf8) } != expected[$0].map { Array($0.utf8) } }
            .map { "\($0): \(found[$0] ?? "absent") instead of \(expected[$0] ?? "absent")" }
    }

    /// Today's vault for a `k-` file.
    static func database(_ name: String) throws -> Database {
        let seed = name.split(separator: "-").dropLast().joined(separator: "-")
        if let special = try RoundTripCase.special(only: seed) { return special }
        return try RoundTripCase.scenario(on: seed)
    }

    /// The XML document of a file, with each protected value replaced with its length in Base64: the inner stream key is
    /// new at each save, everything else of the document is the writer's choice.
    static func maskedXML(_ data: Data, _ name: String) throws -> String {
        let payload = try KDBXFile.decryptPayload(from: data, key: RoundTripCase.KeyType.of(name).key())
        let xml = try #require(String(bytes: payload.bytes[InnerHeader(bytes: payload.bytes).xmlOffset...], encoding: .utf8))
        return xml.components(separatedBy: #"Protected="True">"#).enumerated().map { index, part in
            guard index > 0, let end = part.firstIndex(of: "<") else { return part }
            return "\(part[..<end].count)" + part[end...]
        }.joined(separator: #"Protected="True">"#)
    }

    @Test("The set: every KDF with every cipher, both versions, every way to unlock, four special vaults")
    func coverage() throws {
        #expect(Self.names.count == 10)
        let matrix = Self.names.filter { $0.hasPrefix("kdbx4") }.map { $0.split(separator: "-") }
        #expect(Set(matrix.map { $0[1] + "-" + $0[2] }).count == 6)
        #expect(Set(matrix.map { $0[0] }).count == 2)
        #expect(Set(try Self.names.map { try RoundTripCase.KeyType.of($0) }).count == RoundTripCase.KeyType.allCases.count)
    }

    @Test("A file Kadbix wrote and KeePassXC read opens to the same records", arguments: names)
    func written(name: String) throws {
        let database = try Self.open("k-\(name)")
        #expect(Self.differences(RoundTripRecords.of(database), try Self.expected("k-\(name)")) == [])
    }

    @Test("The same edits today save to the records and the XML KeePassXC read", arguments: names)
    func writer(name: String) throws {
        let key = try RoundTripCase.KeyType.of(name).key()
        let database = try Self.database(name)
        let data = try KDBXDatabase.save(database, key: key, options: .init(upgradesKDBX3: true))
        let reopened = try KDBXDatabase.open(data, key: key)
        #expect(Self.differences(RoundTripRecords.of(reopened), try Self.expected("k-\(name)")) == [])
        let today = try Self.maskedXML(data, name).components(separatedBy: "\n")
        let fixed = try Self.maskedXML(Self.data("k-\(name)"), name).components(separatedBy: "\n")
        #expect(today.count == fixed.count)
        let changed = zip(today, fixed).first { $0.0 != $0.1 }
        #expect(changed == nil, "first changed line of the XML")
    }

    @Test("A file KeePassXC edited and saved opens to the same records", arguments: names)
    func edited(name: String) throws {
        #expect(Self.differences(RoundTripRecords.of(try Self.open("x-\(name)")), try Self.expected("x-\(name)")) == [])
    }

    @Test("Kadbix edits a file KeePassXC saved: only the edited entry changes", arguments: names)
    func editedAgain(name: String) throws {
        let key = try RoundTripCase.KeyType.of(name).key()
        var database = try Self.open("x-\(name)")
        let before = RoundTripRecords.of(database)
        let uuid = try RoundTripCase.secondEdit(&database)
        let after = RoundTripRecords.of(try KDBXDatabase.open(KDBXDatabase.save(database, key: key), key: key))
        let entry = "entry/" + RoundTripRecords.hex(uuid)
        #expect(after[entry + "/String/Password"] == "protected:third password")
        let history = try #require(before[entry + "/historyCount"].flatMap { Int($0) })
        #expect(after[entry + "/historyCount"] == String(history + 1))
        // The state before the edit is the last history item, whole.
        for (path, value) in before where path.hasPrefix(entry + "/") && !path.hasPrefix(entry + "/history") {
            #expect(after[entry + "/history/\(history)" + path.dropFirst(entry.count)] == value, "\(path)")
        }
        let allowed = [
            "/String/Password", "/fieldCount", "/LastModificationTime", "/LocationChanged", "/PreviousParentGroup", "/historyCount",
            "/history/\(history)/"
        ].map { entry + $0 }
        let changed = Self.differences(after, before).filter { line in
            !allowed.contains { line.hasPrefix($0) } && !(line.hasPrefix("group/") && line.contains("/entries: "))
        }
        #expect(changed == [])
    }
}
