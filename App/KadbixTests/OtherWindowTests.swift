// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// #278 (docs/DECISIONS.md ui.one_vault_per_window): each window has its own vault, and the same one is never open in two.
@MainActor
@Suite("Two windows", .timeLimit(.minutes(1)))
struct OtherWindowTests {
    /// Two windows on one list, which holds A and B; A is open in the first.
    @MainActor
    struct Fixture {
        let sandbox: VaultsModelTests.Sandbox
        let first: VaultSession
        let second: VaultSession
        var vaults: VaultsModel { first.vaults }

        init() async throws {
            sandbox = try VaultsModelTests.Sandbox()
            let (vaults, windows, database) = (VaultsModelTests.patient(sandbox.store), OpenVaults(), try UnlockModelTests.database())
            let folder = sandbox.folder.appending(path: "Backups")
            func session() -> VaultSession {
                VaultSession(
                    vaults: vaults, unlock: UnlockModel(open: { _, _ in .success(.inMemory(database)) }, backups: folder), windows: windows)
            }
            (first, second) = (session(), session())
            try vaults.recordOpened(try sandbox.file("B.kdbx"))
            first.picked(try sandbox.file("A.kdbx"))
            await VaultSessionTests.unlockAndWait(first)
            try #require(first.unlockedRow != nil)
        }

        func record(_ name: String) throws -> VaultRecord { try #require(vaults.library.records.first { $0.name.hasPrefix(name) }) }
        var file: URL { sandbox.folder.appending(path: "A.kdbx") }
    }

    @Test("Tapped, picked, or located in the second window: not opened, said, with the way to the first one")
    func refused() async throws {
        let fixture = try await Fixture()
        let (first, second, row) = (fixture.first, fixture.second, try fixture.record("A"))
        var shown = 0
        first.window.show = { shown += 1 }
        let (other, elsewhere) = (try fixture.record("B"), try fixture.sandbox.file("C.kdbx"))
        let ways: [@MainActor () async -> Void] = [
            { await second.open(row) }, { second.picked(fixture.file) },
            { second.locate(other); second.picked(fixture.file) }, { second.locate(row); second.picked(elsewhere) }
        ]
        for (number, way) in ways.enumerated() {
            await way()
            #expect(second.path.isEmpty && second.unlock.fileURL == nil, "way \(number)")
            #expect(second.window.elsewhere?.name == row.name && first.window.elsewhere == nil, "way \(number)")
            second.window.elsewhere?.show()
            #expect(shown == number + 1)
            second.window.elsewhere = nil
        }
        #expect(first.unlockedRow == row.id)
    }

    @Test("Another vault opens there; the first window's own vault opens again in it; both lists say who has what")
    func eachItsOwn() async throws {
        let fixture = try await Fixture()
        let (first, second) = (fixture.first, fixture.second)
        let (rowA, rowB) = (try fixture.record("A"), try fixture.record("B"))
        await second.open(rowB)
        await VaultSessionTests.unlockAndWait(second)
        #expect(second.unlockedRow == rowB.id && first.unlockedRow == rowA.id)
        #expect(second.isOpenElsewhere(rowA.id) && !second.isOpenElsewhere(rowB.id))
        #expect(first.isOpenElsewhere(rowB.id) && !first.isOpenElsewhere(rowA.id))
        first.path = []
        await first.open(rowA)
        #expect(first.path == [.vault] && first.window.elsewhere == nil)
    }

    @Test("Locked, or its window closed: the other window can open it")
    func released() async throws {
        let fixture = try await Fixture()
        fixture.first.requestLock()
        await fixture.second.open(try fixture.record("A"))
        await VaultSessionTests.unlockAndWait(fixture.second)
        #expect(fixture.second.unlockedRow != nil && fixture.second.window.elsewhere == nil)
        let windows = OpenVaults()
        var closed: VaultSession? = VaultSession(vaults: fixture.vaults, unlock: UnlockModel(), windows: windows)
        weak let gone = closed
        closed = nil
        #expect(gone == nil, "the registry does not keep a closed window")
    }

    @Test("Both windows are on the unlock screen of the same vault: the first to unlock has it, a stored password included")
    func bothUnlocking() async throws {
        let fixture = try await Fixture()
        let (first, second) = (fixture.first, fixture.second)
        first.requestLock()
        await second.open(try fixture.record("A"))
        second.unlock.password = "typed"
        first.unlock.unlock()
        #expect(first.unlock.phase == .opening)
        second.unlock.unlock()
        #expect(second.unlock.phase == .locked && second.window.elsewhere != nil && second.unlock.password == "typed")
        second.window.elsewhere = nil
        second.unlock.unlock(withStoredPassword: "stored")
        #expect(second.unlock.phase == .locked && second.window.elsewhere != nil && second.unlock.password.isEmpty)
        await first.unlock.openTask?.value
        #expect(first.unlock.database != nil && second.unlock.database == nil)
    }

    @Test("Remove in the second window: refused while the first has it open, also when it opened during the question")
    func remove() async throws {
        let fixture = try await Fixture()
        let row = try fixture.record("A").id
        fixture.second.askToRemove(row)
        #expect(fixture.second.window.elsewhere != nil && fixture.second.window.removal == nil)
        fixture.second.window.elsewhere = nil
        fixture.second.remove(row)
        #expect(fixture.second.window.elsewhere != nil && fixture.vaults.library.records.contains { $0.id == row })
        #expect(fixture.first.unlockedRow == row)
    }

    @Test("The question before a removal is up in its own window only")
    func question() async throws {
        let fixture = try await Fixture()
        let row = try fixture.record("B").id
        _ = try VaultBackupFolder.store(for: row, in: try #require(fixture.vaults.backups)).add(Data("b".utf8), created: .now)
        fixture.second.askToRemove(row)
        #expect(fixture.second.window.removal?.id == row && fixture.first.window.removal == nil)
        #expect(fixture.second.holdsLaunchWindows)
    }

    @Test("In the app, the windows share the list and the registry; the scene and the alerts are wired", arguments: [
        ("Views/RootView", #"session\.window\.found\(\$0\)"#),
        ("Views/RootView", #"\.modifier\(OtherWindowAlert\(window: session\.window\)\)"#),
        ("Views/RootView", #"isOpenElsewhere: session\.isOpenElsewhere,"#),
        ("Views/OtherWindowAlert", #"Button\("Show That Window"\) \{ elsewhere\.show\(\) \}"#)
    ])
    func wiring(file: String, pattern: String) throws {
        let (one, two) = (VaultSession.app(), VaultSession.app())
        #expect(one.vaults === two.vaults && one.window.all === two.window.all && one.window !== two.window)
        #expect(one.window.all === OpenVaults.shared)
        let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Kadbix/\(file).swift")
        #expect(try String(contentsOf: url, encoding: .utf8).matches(of: try Regex(pattern)).count == 1)
    }
}
