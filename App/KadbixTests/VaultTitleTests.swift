// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// #114 (owner feedback F4): an open vault's title is the database's name (`Meta.DatabaseName`), else the file name,
/// never the root group's name ("Root", « Racine »).
@MainActor
@Suite("Vault title", .timeLimit(.minutes(1)))
struct VaultTitleTests {
    @Test("KeePassXC 2.7.6 password.kdbx: title 'Kadbix fixture' (its DatabaseName), not the root group 'Passwords'")
    func databaseName() throws {
        let outline = try DatabaseOpener.open(
            DatabaseOpenerTests.fixture("keepassxc-2.7.6/password.kdbx"), password: DatabaseOpenerTests.password(),
            options: DatabaseOpener.options())
        // keepassxc-2.7.6/password.expected.xml: <DatabaseName>Kadbix fixture</DatabaseName>; root group "Passwords".
        #expect(outline.databaseName == "Kadbix fixture")
        #expect(outline.name == "Passwords")
        #expect(outline.title(fileURL: URL(filePath: "/x/password.kdbx")) == "Kadbix fixture")
    }

    @Test("pykeepass 4.0 file: its DatabaseName 'Passwords' (keepassxc-cli db-info), not its root group 'Root'")
    func pykeepassName() throws {
        let outline = try UnlockModelTests.outline()
        #expect(outline.databaseName == "Passwords")
        #expect(outline.name == "Root")
        #expect(outline.title(fileURL: URL(filePath: "/x/f.kdbx")) == "Passwords")
    }

    @Test("No database name (KeePassXC db-create leaves it empty): the file name without its extension")
    func fallback() throws {
        let data = try DatabaseOpenerTests.fixture("keepassxc-2.7.10/kdbx-keyfile-only.kdbx")
        let key = try KeyFile(contentsOf: KeyFileUnlockTests.keyFileOnlyURL)
        let outline = try DatabaseOpener.open(data, password: "", keyFile: key, options: DatabaseOpener.options())
        #expect(outline.databaseName.isEmpty)
        #expect(outline.title(fileURL: URL(filePath: "/x/My Vault.kdbx")) == "My Vault")
        #expect(outline.title(fileURL: nil).isEmpty)
    }

    @Test("A database name made of white space falls back to the file name; one with spaces around is trimmed")
    func whiteSpaceName() {
        let root = Group(uuid: UUID())
        for blank in ["  ", "\n\t", "\u{00A0}"] {
            #expect(DatabaseOutline(root, databaseName: blank).title(fileURL: URL(filePath: "/x/My Vault.kdbx")) == "My Vault")
        }
        #expect(DatabaseOutline(root, databaseName: " Named ").title(fileURL: nil) == "Named")
    }

    @Test("The screen's title in every phase: the file name until it opens, then the database's name")
    func screenTitle() async throws {
        let outline = try DatabaseOpener.open(
            DatabaseOpenerTests.fixture("keepassxc-2.7.6/password.kdbx"), password: DatabaseOpenerTests.password(),
            options: DatabaseOpener.options())
        let model = UnlockModel { _, _ in .success(outline) }
        #expect(model.title.isEmpty)
        model.choose(URL(filePath: "/x/password.kdbx"))
        #expect(model.title == "password")
        model.unlock()
        await model.openTask?.value
        #expect(model.title == "Kadbix fixture", "never the root group 'Passwords'")
        model.lock()
        #expect(model.title == "password")
    }
}
