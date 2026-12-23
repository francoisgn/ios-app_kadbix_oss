// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// #286: a save whose end the user was never told of is said at the next launch. The record itself, without a vault.
@MainActor
@Suite("Save journal")
struct SaveJournalTests {
    static let row = UUID()
    static let day = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// A folder, and the journal of each launch of the app on it.
    final class Launches {
        let folder = FileManager.default.temporaryDirectory.appending(path: "journal-\(UUID().uuidString)")
        @MainActor func next() -> SaveJournal { SaveJournal(folder: folder) }
        var files: [URL] { (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] }
        deinit { try? FileManager.default.removeItem(at: folder) }
    }

    @Test("A record outlives the app: the next launch finds its row, its date and its ending; this one does not call it left over")
    func roundTrip() {
        let launches = Launches()
        let first = launches.next()
        #expect(first.leftovers().isEmpty)
        first.write(.underway, for: Self.row, at: Self.day)
        #expect(first.leftovers().isEmpty, "the save may still run here")
        #expect(first.ending(of: Self.row) == .underway)
        #expect(launches.next().leftovers() == [.init(row: Self.row, date: Self.day, ending: .underway)])
        first.update(.conflict, for: Self.row, at: Self.day)
        #expect(launches.next().leftovers().map(\.ending) == [.conflict])
        first.remove(Self.row)
        #expect(launches.next().leftovers().isEmpty)
        #expect(launches.files.isEmpty)
    }

    @Test("A record removed with its row is not written again when its save ends")
    func removedRow() {
        let launches = Launches()
        let journal = launches.next()
        journal.write(.underway, for: Self.row)
        journal.remove(Self.row)
        journal.update(.timeUp, for: Self.row)
        #expect(launches.files.isEmpty)
    }

    @Test("Only the row's identifier, a date and a kind are written, out of the device's backups, readable while it is locked")
    func content() throws {
        let launches = Launches()
        launches.next().write(.underway, for: Self.row, at: Self.day)
        let file = try #require(launches.files.first)
        #expect(file.lastPathComponent == "\(Self.row.uuidString).json")
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(Set(object.keys) == ["date", "ending"])
        #expect(object["ending"] as? String == "underway")
        let excluded = try URL(filePath: launches.folder.path(percentEncoded: false))
            .resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        #expect(excluded == true)
        #expect(SaveJournal.writingOptions.contains(.completeFileProtectionUntilFirstUserAuthentication))
    }

    @Test("A damaged record, or one of a later version, still says that a save was under way; a stranger's file says nothing",
          arguments: ["", "{", "[]", "{\"ending\":7}", "{\"ending\":\"later\",\"date\":800000000,\"new\":1}"])
    func tolerant(text: String) throws {
        let launches = Launches()
        try FileManager.default.createDirectory(at: launches.folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: launches.folder.appending(path: "\(Self.row.uuidString).json"))
        try Data(text.utf8).write(to: launches.folder.appending(path: "notes.txt"))
        let journal = launches.next()
        #expect(journal.leftovers() == [.init(row: Self.row, date: text.contains("later") ? Self.day : nil, ending: .underway)])
        journal.remove(Self.row)
        #expect(launches.next().leftovers().isEmpty)
    }

    @Test("Records of rows that no longer exist go; those of this launch stay")
    func sweep() {
        let launches = Launches()
        let (kept, gone, live) = (UUID(), UUID(), UUID())
        let first = launches.next()
        first.write(.underway, for: kept)
        first.write(.underway, for: gone)
        let second = launches.next()
        second.write(.underway, for: live)
        second.keep(only: [kept])
        #expect(Set(launches.next().leftovers().map(\.row)) == [kept, live])
    }

    @Test("A folder that cannot be made: nothing is recorded, nothing fails")
    func noFolder() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "journal-\(UUID().uuidString)")
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let journal = SaveJournal(folder: file)
        journal.write(.underway, for: Self.row)
        journal.update(.saved, for: Self.row)
        journal.remove(Self.row)
        #expect(journal.leftovers().isEmpty)
    }

    @Test("What is said at the next launch is what would have been said at once", arguments: SaveMessageTests.errors)
    func sameWords(error: VaultWriteError) throws {
        let problem = UnlockModel.SaveProblem.write(error)
        let told = try #require(SaveJournal.Ending(problem).problem)
        if SaveMessage.reason(error).key.contains("(%@)") {
            // Its code is not recorded.
            #expect(told == .unknownCause)
        } else {
            #expect(SaveMessage.reason(told).key == SaveMessage.reason(problem).key)
        }
        #expect(SaveMessage.title(.init(problem: told, vault: "V", lockedMeanwhile: true)).key
            == SaveMessage.title(.init(problem: problem, vault: "V", lockedMeanwhile: true)).key)
    }
}
