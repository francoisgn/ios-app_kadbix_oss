// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// What an import would bring, asked before it (#252): the same numbers as the import itself then gives.
@Suite("Import preview")
struct DatabaseImportPreviewTests {
    @Test("Counts the entries and folders outside the source's bin, and the bin's entries apart")
    func counts() throws {
        let source = try DatabaseImportTests.source()
        var target = try DatabaseImportTests.target()
        let preview = target.database.importPreview(of: source.database)
        #expect(preview == ImportPreview(entries: 3, groups: 2, conflicts: 0, recycleBinEntries: 1))
        let result = try target.database.importEntries(
            from: source.database, options: DatabaseImportTests.options, now: DatabaseImportTests.now)
        #expect(preview.entries == result.entries.count)
        #expect(preview.recycleBinEntries == result.recycleBinEntries.count)
    }

    @Test("Counts the entries whose identifier the vault already has, a group's included; the vault is not changed")
    func conflicts() throws {
        var source = try DatabaseImportTests.source()
        let target = try DatabaseImportTests.target()
        source.database.root.entries[0].uuid = target.entryB
        source.database.root.groups[0].entries[0].uuid = target.root
        let before = ModelDump.text(target.database)
        #expect(target.database.importPreview(of: source.database).conflicts == 2)
        #expect(ModelDump.text(target.database) == before)
    }

    @Test("Nothing outside the bin: no entry to import, the bin's are counted")
    func onlyBin() throws {
        var source = try DatabaseImportTests.source()
        source.database.root.entries = []
        source.database.root.groups.removeFirst()
        let preview = try DatabaseImportTests.target().database.importPreview(of: source.database)
        #expect(preview == ImportPreview(entries: 0, groups: 0, conflicts: 0, recycleBinEntries: 1))
    }
}
