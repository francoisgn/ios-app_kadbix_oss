// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// LOT-025 part 1 (#34, owner feedback F2): an entry's detail, from the KeePassXC 2.7.6 fixture `password.kdbx`, whose
/// content is known from `keepassxc-cli export` (`keepassxc-2.7.6/password.expected.xml`, entry "Sample login").
@MainActor
@Suite("Entry detail", .timeLimit(.minutes(1)))
struct EntryDetailTests {
    static func outline() throws -> DatabaseOutline {
        try DatabaseOpener.open(
            DatabaseOpenerTests.fixture("keepassxc-2.7.6/password.kdbx"), password: DatabaseOpenerTests.password(),
            options: DatabaseOpener.options())
    }

    static func sampleLogin() throws -> EntryDetail {
        let row = try #require(try outline().entries.first { $0.title == "Sample login" })
        return EntryDetail(row.entry)
    }

    @Test("Standard fields first (user name, password, URL, notes), then custom fields; OTP fields left for part 2")
    func fieldOrder() throws {
        let detail = try Self.sampleLogin()
        #expect(detail.title == "Sample login")
        #expect(detail.fields.map(\.key) == ["UserName", "Password", "URL", "Notes", "Recovery code"])
        #expect(!detail.fields.contains { $0.key == "otp" || $0.key.hasPrefix("TimeOtp-") })
    }

    @Test("Kinds: the password and protected custom fields are secret; the URL and the notes have their own kind")
    func kinds() throws {
        let detail = try Self.sampleLogin()
        let kinds = Dictionary(uniqueKeysWithValues: detail.fields.map { ($0.key, $0.kind) })
        #expect(kinds["UserName"] == .text)
        #expect(kinds["Password"] == .secret)
        #expect(kinds["URL"] == .url)
        #expect(kinds["Notes"] == .notes)
        #expect(kinds["Recovery code"] == .secret, "protected in memory: masked like a password")
    }

    @Test("Values as written by KeePassXC, Unicode included; tags split")
    func values() throws {
        let detail = try Self.sampleLogin()
        let values = Dictionary(uniqueKeysWithValues: detail.fields.map { ($0.key, $0.text) })
        #expect(values["UserName"] == "alice@example.invalid")
        #expect(values["Password"] == "correct-horse-battery-staple")
        #expect(values["URL"] == "https://example.invalid/login")
        #expect(values["Notes"] == "Unicode check: é à ü ß 日本語 🔐")
        #expect(values["Recovery code"] == "RC-0001-0002")
        #expect(detail.tags == ["sample", "web"])
    }

    @Test("Empty standard fields are not listed; a password field is listed even when empty only if present")
    func emptyFields() throws {
        let detail = try Self.sampleLogin()
        #expect(detail.fields.allSatisfy { !($0.text ?? "").isEmpty || $0.kind == .secret })
    }

    @Test("Only http and https URLs open; never cmd://, javascript: or a field reference")
    func openableURLs() {
        #expect(EntryDetail.openableURL("https://example.invalid/login")?.host() == "example.invalid")
        #expect(EntryDetail.openableURL("  http://example.invalid  ") != nil)
        #expect(EntryDetail.openableURL("HTTPS://EXAMPLE.INVALID") != nil)
        #expect(EntryDetail.openableURL("cmd://calc.exe") == nil)
        #expect(EntryDetail.openableURL("javascript:alert(1)") == nil)
        #expect(EntryDetail.openableURL("{REF:U@I:46C9B1FFBD4ABC4BBB260C6190BAD20C}") == nil)
        #expect(EntryDetail.openableURL("example.invalid") == nil)
        #expect(EntryDetail.openableURL("") == nil)
    }

    @Test("No value in descriptions or dumps of the detail")
    func noLeak() throws {
        let detail = try Self.sampleLogin()
        var dumped = ""
        dump(detail, to: &dumped)
        for text in ["\(detail)", String(reflecting: detail), dumped] {
            #expect(!text.contains("correct-horse-battery-staple"), "\(text)")
            #expect(!text.contains("RC-0001-0002"))
        }
    }

    @Test("Opening an entry pushes it; locking the vault pops it (no entry stays on screen after a lock)")
    func navigationAndLock() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let outline = try Self.outline()
        let session = VaultSession(
            vaults: VaultsModel(store: sandbox.store),
            unlock: UnlockModel { _, _ in .success(outline) })
        session.picked(try sandbox.file("A.kdbx"))
        await VaultSessionTests.unlockAndWait(session)
        let entry = try #require(outline.entries.first { $0.title == "Sample login" })
        session.path.append(.entry(entry.id))
        #expect(session.path == [.vault, .entry(entry.id)])
        #expect(session.entryDetail(entry.id)?.title == "Sample login")
        session.deviceLocked()
        session.unlockChanged()
        #expect(session.path == [.vault], "the entry screen is gone once locked")
        #expect(session.entryDetail(entry.id) == nil, "nothing to show while locked")
    }
}
