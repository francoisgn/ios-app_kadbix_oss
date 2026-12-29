// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// A vault open on a real file, and another KDBX file to import into it (#252). Synthetic content, throwaway passwords.
@MainActor
struct ImportFixture {
    /// Source root ─┬─ entry "Loose" (attachment, history)
    ///              ├─ Banking ─ entry "Card"
    ///              └─ Bin (recycle bin) ─ entry "Deleted"
    struct Source {
        let url: URL
        let loose: UUID, card: UUID, deleted: UUID
    }

    static let password = "import-source"
    let flow: SaveFlowTests.Flow
    let source: Source
    var session: VaultSession { flow.session }
    var unlock: UnlockModel { flow.unlock }
    var imports: ImportModel { session.imports }

    init(password: String? = Self.password, keyFile: KeyFile? = nil, change: (inout Database) -> Void = { _ in }) async throws {
        flow = try await SaveFlowTests.Flow(keepRunning: { _ in {} })
        flow.session.announce = { _ in }
        source = try Self.write(
            to: flow.sandbox.folder.appending(path: "Old phone.kdbx"), password: password, keyFile: keyFile, change: change)
    }

    static func entry(_ title: String, password: String = "synthetic") -> Entry {
        Entry(fields: [EntryField(key: "Title", value: .plain(title)), EntryField(key: "Password", value: .secret(password))])
    }

    static func write(
        to url: URL, password: String?, keyFile: KeyFile? = nil, change: (inout Database) -> Void = { _ in }
    ) throws -> Source {
        var database = try UnlockModelTests.database()
        var loose = entry("Loose"), banking = Group(name: "Banking"), bin = Group(name: "Bin")
        let card = entry("Card"), deleted = entry("Deleted")
        var old = entry("Loose", password: "before")
        old.uuid = loose.uuid
        loose.history = [old]
        loose.binaries = [EntryBinary(key: "note.txt", ref: 0)]
        banking.entries = [card]
        bin.entries = [deleted]
        database.root.name = "Source"
        database.root.groups = [banking, bin]
        database.root.entries = [loose]
        database.binaries = [InnerBinary(flags: 0, content: [1, 2, 3])]
        database.deletedObjects = []
        database.meta.recycleBinUUID = bin.uuid
        database.meta.recycleBinEnabled = true
        change(&database)
        let opening = DatabaseOpener.options()
        let options = KDBXSaveOptions(
            argon2MemoryCeilingBytes: opening.argon2MemoryCeilingBytes, readBack: opening,
            shouldCancel: opening.shouldCancel)
        let key = try CompositeKey(password: password, keyFile: keyFile)
        try Data(KDBXDatabase.save(database, key: key, options: options)).write(to: url)
        return Source(url: url, loose: loose.uuid, card: card.uuid, deleted: deleted.uuid)
    }

    /// The button, the picker's answer, the password, then the preview.
    @discardableResult
    func preview(password: String = Self.password) async throws -> ImportFlow {
        imports.start()
        try #require(imports.isPicking)
        imports.isPicking = false
        imports.picked(source.url)
        let flow = try #require(imports.flow)
        flow.password = password
        flow.open()
        await flow.task?.value
        guard case .preview = flow.step else {
            throw Refused(description: "\(flow.step) \(String(describing: flow.problem))")
        }
        return flow
    }

    struct Refused: Error, CustomStringConvertible { let description: String }

    /// "Import", to its end.
    func run(_ flow: ImportFlow) async {
        flow.start()
        await flow.task?.value
    }

    /// The vault as its file has it now.
    func stored() async throws -> Database {
        try #require(try await VaultOpenTests.opened(self.flow.url).database)
    }

    static func titles(_ group: Group?) -> [String] {
        (group?.entries ?? []).compactMap { $0.field("Title")?.value.text }
    }

    /// Every entry's title, whatever its group.
    static func allTitles(_ database: Database?) -> [String] {
        var found: [String] = [], pending = [database?.root].compactMap(\.self)
        while let group = pending.popLast() {
            found += titles(group)
            pending += group.groups
        }
        return found.sorted()
    }
}
