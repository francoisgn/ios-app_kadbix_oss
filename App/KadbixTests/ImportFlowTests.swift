// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// #252: a KDBX file into the open vault, from the button to the file read again. Real files, the app's own opener and
/// saver.
@MainActor
@Suite("Import a KDBX file", .timeLimit(.minutes(3)))
struct ImportFlowTests {
    typealias Fixture = ImportFixture

    // MARK: The way through

    @Test("Preview, a new group, import: the entries are in the vault's file with their content, the source is as it was")
    func newGroup() async throws {
        let fixture = try await Fixture()
        let before = try Data(contentsOf: fixture.source.url)
        let titles = Fixture.allTitles(fixture.unlock.database)
        let rows = fixture.session.vaults.library.records
        let flow = try await fixture.preview()
        #expect(flow.step == .preview(ImportPreview(entries: 2, groups: 1, conflicts: 0, recycleBinEntries: 1)))
        #expect(flow.place == .newGroup)
        #expect(flow.groupName == ImportFlow.proposedName(for: fixture.source.url))
        #expect(flow.groupName.hasPrefix("Import Old phone "))
        #expect(!fixture.unlock.hasUnsavedChanges, "nothing changed before Import")
        flow.groupName = "From the old phone"
        await fixture.run(flow)
        #expect(flow.step == .ended(.imported(ImportReport(imported: 2, group: "From the old phone"))))
        #expect(!fixture.unlock.hasUnsavedChanges && !fixture.unlock.isSaving)
        let stored = try await fixture.stored()
        let group = try #require(stored.root.groups.first { $0.name == "From the old phone" })
        #expect(Fixture.titles(group) == ["Loose"])
        #expect(group.groups.map(\.name) == ["Banking"])
        let loose = try #require(stored.entry(fixture.source.loose))
        #expect(loose.history.count == 1 && loose.binaries.map(\.key) == ["note.txt"])
        #expect(Fixture.allTitles(stored) == (titles + ["Card", "Loose"]).sorted())
        #expect(Fixture.allTitles(fixture.unlock.database) == Fixture.allTitles(stored))
        // Only read: the same bytes, no row in My Vaults, no key kept.
        #expect(try Data(contentsOf: fixture.source.url) == before)
        #expect(fixture.session.vaults.library.records.map(\.name) == rows.map(\.name))
        #expect(flow.source == nil && flow.password.isEmpty)
    }

    @Test("The top group with the file's groups, or without them", arguments: [ImportFlow.Place.topKeepingGroups, .topFlat])
    func topGroup(place: ImportFlow.Place) async throws {
        let fixture = try await Fixture()
        let groups = try #require(fixture.unlock.database?.root.groups.map(\.name))
        #expect(groups.contains("Banking"), "the vault has one too: reused, not doubled")
        let flow = try await fixture.preview()
        flow.place = place
        flow.groupName = ""
        #expect(flow.canImport, "no name to give")
        await fixture.run(flow)
        let stored = try await fixture.stored()
        #expect(flow.step == .ended(.imported(ImportReport(imported: 2, group: stored.root.name))))
        #expect(Fixture.titles(stored.root).contains("Loose"))
        #expect(stored.root.groups.map(\.name) == groups)
        let banking = stored.root.groups.first { $0.name == "Banking" }
        #expect(Fixture.titles(banking).contains("Card") == (place == .topKeepingGroups))
        #expect(Fixture.titles(stored.root).contains("Card") == (place == .topFlat))
    }

    @Test("Imported twice: the second time says how many are already there, and keeps both")
    func keepsBoth() async throws {
        let fixture = try await Fixture()
        await fixture.run(try await fixture.preview())
        fixture.imports.flow = nil
        let again = try await fixture.preview()
        #expect(again.step == .preview(ImportPreview(entries: 2, groups: 1, conflicts: 2, recycleBinEntries: 1)))
        await fixture.run(again)
        guard case .ended(.imported) = again.step else {
            Issue.record("\(again.step)")
            return
        }
        #expect(Fixture.allTitles(try await fixture.stored()).filter { $0 == "Card" }.count == 2)
    }

    // MARK: What unlocks the source

    enum Protection: CaseIterable { case password, keyFile, both, emptyPassword }

    @Test("A source with a password, a key file, both, or an empty password opens", arguments: Protection.allCases)
    func protections(protection: Protection) async throws {
        let keyURL = DatabaseOpenerTests.fixtures.appending(path: "keepassxc-2.7.10/kdbx40-argon2id-chacha20-keyfile.keyx")
        let hasKeyFile = protection == .keyFile || protection == .both
        let password: String? = switch protection {
        case .password, .both: Fixture.password
        case .keyFile: nil
        case .emptyPassword: ""
        }
        let fixture = try await Fixture(password: password, keyFile: hasKeyFile ? try KeyFile(contentsOf: keyURL) : nil)
        fixture.imports.start()
        fixture.imports.picked(fixture.source.url)
        let flow = try #require(fixture.imports.flow)
        flow.password = password ?? ""
        if hasKeyFile { flow.setKeyFile(keyURL) }
        flow.open()
        await flow.task?.value
        guard case .preview = flow.step else {
            Issue.record("\(flow.step) \(String(describing: flow.problem))")
            return
        }
    }

    @Test("A wrong password says so, the field is empty, the open vault and its row are as they were; the right one then works")
    func wrongPassword() async throws {
        let fixture = try await Fixture()
        let (state, row, phase) = (fixture.unlock.editState, fixture.session.openRow, fixture.unlock.phase)
        fixture.imports.start()
        fixture.imports.picked(fixture.source.url)
        let flow = try #require(fixture.imports.flow)
        flow.password = "wrong"
        flow.open()
        #expect(flow.password.isEmpty)
        await flow.task?.value
        #expect(flow.step == .source && flow.problem == .open(.wrongPassword))
        #expect(fixture.unlock.editState == state && fixture.unlock.phase == phase)
        #expect(fixture.session.openRow == row)
        #expect(fixture.unlock.takeBiometricCandidate() == nil)
        flow.password = Fixture.password
        flow.open()
        await flow.task?.value
        #expect(flow.problem == nil)
        guard case .preview = flow.step else {
            Issue.record("\(flow.step)")
            return
        }
    }

    @Test("A damaged file, one that is no vault, one too large: said, nothing imported")
    func badFiles() async throws {
        let fixture = try await Fixture()
        let state = fixture.unlock.editState
        let bytes = try Data(contentsOf: fixture.source.url)
        let damaged = fixture.flow.sandbox.folder.appending(path: "Damaged.kdbx")
        try bytes.prefix(bytes.count - 40).write(to: damaged)
        let text = fixture.flow.sandbox.folder.appending(path: "Text.kdbx")
        try Data("not a vault, whatever its name".utf8).write(to: text)
        fixture.imports.start()
        fixture.imports.picked(damaged)
        let flow = try #require(fixture.imports.flow)
        for (file, expected) in [(damaged, DatabaseOpenError.damaged), (text, .notADatabase)] {
            flow.choose(file)
            flow.password = Fixture.password
            flow.open()
            await flow.task?.value
            #expect(flow.problem == .open(expected))
        }
        fixture.imports.openSource = { _, _ in .failure(.tooLarge) }
        fixture.imports.start()
        fixture.imports.picked(fixture.source.url)
        let large = try #require(fixture.imports.flow)
        large.open()
        await large.task?.value
        #expect(large.problem == .open(.tooLarge) && large.source == nil)
        #expect(fixture.unlock.editState == state)
    }

    @Test("The open vault is refused: by its path, through a link, or as an exact copy; another file can be chosen instead")
    func sameVault() async throws {
        let fixture = try await Fixture()
        let folder = fixture.flow.sandbox.folder
        let link = folder.appending(path: "Link to it.kdbx"), copy = folder.appending(path: "Copy of it.kdbx")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture.flow.url)
        try FileManager.default.copyItem(at: fixture.flow.url, to: copy)
        for url in [fixture.flow.url, link] {
            fixture.imports.start()
            fixture.imports.picked(url)
            let flow = try #require(fixture.imports.flow)
            #expect(flow.problem == .openVault && !flow.canOpen)
            flow.open()
            #expect(flow.step == .source)
        }
        let flow = try #require(fixture.imports.flow)
        flow.choose(copy)
        #expect(flow.problem == nil)
        flow.password = try DatabaseOpenerTests.password()
        flow.open()
        await flow.task?.value
        #expect(flow.step == .source && flow.problem == .openVault && flow.source == nil)
        flow.choose(fixture.source.url)
        #expect(flow.problem == nil && flow.canOpen)
    }

    @Test("A file with nothing to import, or a name that cannot be stored: Import is off")
    func importIsOff() async throws {
        let empty = try await Fixture { database in
            database.root.entries = []
            database.root.groups.removeFirst()
        }
        #expect(try await !empty.preview().canImport)
        let fixture = try await Fixture()
        let flow = try await fixture.preview()
        #expect(flow.canImport)
        for name in ["", "  ", "a\u{1}b"] {
            flow.groupName = name
            #expect(!flow.canImport, "\(name.debugDescription)")
        }
    }
}
