// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

extension ImportSaveTests {
    /// An open vault, and a source of three entries ("One" and "Two" at the top, "Three" in the group Sub).
    @MainActor
    struct Setup {
        let sandbox: VaultsModelTests.Sandbox
        let held = SaveStateTests.HeldSave()
        let session: VaultSession
        let source: Database
        var unlock: UnlockModel { session.unlock }
        var imports: ImportModel { session.imports }
        var flow: ImportFlow? { session.imports.flow }
        /// What the next launch would find about the vault on screen.
        var recorded: SaveJournal.Ending? {
            SaveJournal(folder: sandbox.folder.appending(path: "Saves")).leftovers().first?.ending
        }

        init() async throws {
            sandbox = try VaultsModelTests.Sandbox()
            let (held, database) = (held, try UnlockModelTests.database())
            session = VaultSession(
                vaults: VaultsModelTests.patient(sandbox.store),
                unlock: UnlockModel(
                    open: { _, _ in .success(.inMemory(database)) }, save: { await held.run($0, $1) },
                    backups: sandbox.folder.appending(path: "Backups"), keepRunning: { _ in {} }),
                journal: SaveJournal(folder: sandbox.folder.appending(path: "Saves")))
            var sub = Group(name: "Sub")
            sub.entries = [ImportFixture.entry("Three")]
            var other = database
            other.root.groups = [sub]
            other.root.entries = [ImportFixture.entry("One"), ImportFixture.entry("Two")]
            other.meta.recycleBinUUID = nil
            source = other
            session.announce = { _ in }
            session.picked(try sandbox.file("Family.kdbx"))
            await VaultSessionTests.unlockAndWait(session)
            let opened = OpenedVault(database: other, saving: VaultSaveContext(
                key: try CompositeKey(password: "", keyFile: nil), openOptions: DatabaseOpener.options(),
                fingerprint: VaultFingerprint(contents: Data("source".utf8), modificationDate: nil)))
            imports.openSource = { _, _ in .success(opened) }
        }

        func preview() async throws -> ImportFlow {
            imports.start()
            imports.isPicking = false
            imports.picked(try sandbox.file("Old.kdbx"))
            let flow = try #require(flow)
            flow.password = "typed"
            flow.open()
            await flow.task?.value
            guard case .preview = flow.step else { throw ImportFixture.Refused(description: "\(flow.step)") }
            return flow
        }

        /// The file read again is what the last save was given, `change`d.
        func readsBack(_ change: @escaping @Sendable (Int, inout Database) -> Void = { _, _ in }) {
            let held = held
            imports.readBack = { _, _ in
                guard var vault = held.requests.last?.database else { return nil }
                change(held.requests.count, &vault)
                return vault
            }
        }

        func titles() -> [String] { ImportFixture.allTitles(unlock.database) }
    }

    nonisolated static func tamper(_ title: String, in vault: inout Database) {
        func walk(_ group: inout Group) {
            for index in group.entries.indices where group.entries[index].field("Title")?.value.text == title {
                group.entries[index].notesForTest("altered")
            }
            for index in group.groups.indices { walk(&group.groups[index]) }
        }
        walk(&vault.root)
    }
}

private extension Entry {
    mutating func notesForTest(_ text: String) {
        fields.append(EntryField(key: "Notes", value: .plain(text)))
    }
}
