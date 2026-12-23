// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// LOT-040 part 2, the editor's edge cases after review round 1 of #203: keys typed with spaces, tags the file cannot
/// store, values that are not text (replace or clear), and a draft that meets the recycle bin.
@MainActor
@Suite("Entry editor, edge cases", .timeLimit(.minutes(1)))
struct EntryEditorEdgeTests {
    static func opened(_ database: Database) async -> UnlockModel {
        let unlock = UnlockModel { _, _ in .success(.inMemory(database)) }
        unlock.choose(URL(filePath: "/x/vault.kdbx"))
        unlock.unlock()
        await unlock.openTask?.value
        return unlock
    }

    @Test("A name with spaces around it, and a tag the file cannot store, show their issue under their field")
    func keyAndTagIssues() async throws {
        let editor = try EntryEditorTests.editor(try await EntryEditorTests.opened())
        editor.addCustomField()
        let added = try #require(editor.draft.customFields.last)
        editor.draft.customFields[editor.draft.customFields.count - 1].key = " PIN"
        #expect(editor.issues(forCustomField: added.id) == [.untrimmedKey(added.id)])
        editor.draft.customFields[editor.draft.customFields.count - 1].key = "PIN"
        editor.tagsText = "ok, bad\u{1}tag"
        #expect(editor.tagIssues == [.unwritableTag("bad\u{1}tag")])
        #expect(!editor.canSave)
    }

    @Test("A protected value that is not text can be cleared; the draft is then valid")
    func clearBinaryValue() async throws {
        var database = try EntryDetailTests.database()
        var entry = Entry(fields: [EntryField(key: "Title", value: .plain("Binary"))])
        entry.fields.append(EntryField(key: "Raw", value: .protected(SecretBytes([0xFF, 0xFE, 0x00]))))
        try database.add(entry, to: database.root.uuid, now: KDBXTimestamp(secondsSinceYearOne: 63_000_000_000))
        let unlock = await Self.opened(database)
        let editor = EntryEditorModel(draft: try #require(unlock.entryDraft(entry.uuid)), unlock: unlock)
        let raw = try #require(editor.draft.customFields.first { $0.key == "Raw" })
        #expect(raw.isNotText)
        editor.draft.customFields[0].isProtected = false
        #expect(editor.issues(forCustomField: raw.id) == [.notText(.custom(raw.id))])
        editor.clearCustomField(raw.id)
        #expect(editor.draft.customFields.first?.isNotText == false)
        #expect(editor.issues.isEmpty)
        #expect(editor.save())
        #expect(unlock.database?.entry(entry.uuid)?.field("Raw")?.value.text == "")
    }

    @Test("Text typed into a value that is not text is no change but an issue: Cancel still asks (#203 round 3)")
    func typedIntoBinaryAsksOnCancel() async throws {
        var database = try EntryDetailTests.database()
        var entry = Entry(fields: [EntryField(key: "Title", value: .plain("Binary"))])
        entry.fields.append(EntryField(key: "Raw", value: .protected(SecretBytes([0xFF, 0xFE, 0x00]))))
        try database.add(entry, to: database.root.uuid, now: KDBXTimestamp(secondsSinceYearOne: 63_000_000_000))
        let unlock = await Self.opened(database)
        let editor = EntryEditorModel(draft: try #require(unlock.entryDraft(entry.uuid)), unlock: unlock)
        #expect(!editor.confirmsCancel, "untouched")
        editor.draft.customFields[0].text = "typed"
        #expect(!editor.hasChanges)
        #expect(!editor.issues.isEmpty)
        #expect(editor.confirmsCancel)
        #expect(!editor.canSave)
    }

    @Test("A new entry in the recycle bin is refused with its notice; the editor stays, nothing is added")
    func newEntryInBin() async throws {
        let folder = "keepassxc-2.7.10/"
        let data = try DatabaseOpenerTests.fixture(folder + "kdbx-recyclebin.kdbx")
        let key = try KeyFile(contentsOf: DatabaseOpenerTests.fixtures.appending(path: folder + "kdbx-recyclebin.keyx"))
        let database = try DatabaseOpener.openDatabase(data, password: "", keyFile: key, options: DatabaseOpener.options())
        let unlock = await Self.opened(database)
        let bin = try #require(try EntryEditorTests.outline(unlock).recycleBin)
        let editor = EntryEditorModel(draft: try #require(unlock.newEntryDraft(in: bin.id)), unlock: unlock)
        editor.draft.title.text = "In the bin"
        #expect(!editor.save())
        #expect(editor.notice == .inRecycleBin)
        #expect(editor.notice?.closesEditor == false, "what was typed is kept (#213)")
        #expect(try EntryEditorTests.outline(unlock).recycleBin?.entries.count == bin.entries.count)
        #expect(!unlock.hasUnsavedChanges)
    }
}
