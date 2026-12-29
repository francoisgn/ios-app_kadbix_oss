// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// #276: the question before a vault that has backups leaves the list, from the session to the screen.
@MainActor
@Suite("Backups of a vault that leaves the list: the question", .timeLimit(.minutes(1)))
struct BackupsWithRowScreenTests {
    @Test("In the session: Remove asks, then the answer removes; the launch windows wait")
    func session() async throws {
        let fixture = try await PlacesModelTests.fixture()
        let (session, vaults) = (fixture.session, fixture.session.vaults)
        let row = try #require(session.unlockedRow)
        let root = try #require(vaults.backups)
        #expect(root == session.unlock.backups)
        let store = try VaultBackupFolder.store(for: row, in: root)
        defer { try? FileManager.default.removeItem(at: store.directory) }
        _ = try store.add(Data("old".utf8), created: .now)
        session.askToRemove(row)
        #expect(session.window.removal?.id == row && session.unlockedRow == row, "still open while it is asked")
        session.path = []
        #expect(session.holdsLaunchWindows)
        session.window.removal = nil
        session.remove(row)
        await vaults.tidying?.value
        #expect(session.unlockedRow == nil && vaults.library.records.isEmpty && !session.holdsLaunchWindows)
        session.window.removal = VaultRemoval(id: row, name: "A", backups: 1, isFileMissing: false)
        #expect(session.holdsLaunchWindows, "by the question alone")
        #expect(!FileManager.default.fileExists(atPath: store.directory.path(percentEncoded: false)))
    }

    @Test("Unsaved changes are said before the question")
    func unsavedChanges() async throws {
        let fixture = try await PlacesModelTests.fixture()
        let (session, vaults) = (fixture.session, fixture.session.vaults)
        let row = try #require(session.unlockedRow)
        let store = try VaultBackupFolder.store(for: row, in: try #require(vaults.backups))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        _ = try store.add(Data("old".utf8), created: .now)
        try SaveStateTests.edit(session.unlock, "Edited")
        session.askToRemove(row)
        #expect(session.window.removal == nil && session.leaveRefused && session.unlockedRow == row)
    }

    @Test("What the question says: how many, or not when they cannot be counted, and the missing file")
    func message() throws {
        func said(_ backups: Int?, missing: Bool) -> [String] {
            VaultRemovalAlert.message(VaultRemoval(id: UUID(), name: "A", backups: backups, isFileMissing: missing)).map(\.key)
        }
        #expect(said(3, missing: false).count == 1 && said(3, missing: false).first?.contains("%@") == true)
        #expect(said(nil, missing: false).first?.contains("%@") == false)
        #expect(said(3, missing: true).count == 2)
    }

    @Test("The screens: Remove asks, the question's button removes, and the swipe does not take the row away by itself", arguments: [
        ("RootView", #"remove: session\.askToRemove,"#, 1),
        ("RootView", #"\.modifier\(VaultRemovalAlert\(window: session\.window, remove: session\.remove\)\)"#, 1),
        ("VaultRemovalAlert", #"Button\("Remove and Delete Backups", role: \.destructive\) \{ remove\(removal\.id\) \}"#, 1),
        ("../Library/VaultSession+Saving", #"let outcome = await save\.value\s*if let row \{ vaults\.saveEnded\(row\) \}"#, 1),
        ("MyVaultsView", #"Button\("Remove", [^\n]*role: \.destructive"#, 0)
    ])
    func screens(file: String, pattern: String, count: Int) throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Kadbix/Views/\(file).swift")
        #expect(try String(contentsOf: url, encoding: .utf8).matches(of: try Regex(pattern)).count == count)
    }
}
