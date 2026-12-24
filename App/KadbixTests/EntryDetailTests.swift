// SPDX-License-Identifier: MPL-2.0
import Foundation
import SwiftUI
import Testing
@testable import KDBXKit
@testable import Kadbix

/// LOT-025 part 1 (#34, owner feedback F2): an entry's detail, from the KeePassXC 2.7.6 fixture `password.kdbx`, whose
/// content is known from `keepassxc-cli export` (`keepassxc-2.7.6/password.expected.xml`, entry "Sample login").
@MainActor
@Suite("Entry detail", .timeLimit(.minutes(1)))
struct EntryDetailTests {
    @Test("Modified and created read as footer text of the last section, not as field rows (owner feedback F23, #165)")
    func datesInFooter() throws {
        let view = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Kadbix/Views/EntryDetailView.swift")
        let text = try String(contentsOf: view, encoding: .utf8)
        // Each date is written once, in the footer helper; every section's footer may call it, no row does.
        #expect(text.matches(of: try Regex(#"Text\("(Modified|Created) "#)).count == 2, "each date written once")
        let helper = #"func datesFooter\([^)]*\)[^{]*\{(?:\n[^\n]*){1,6}?Text\("Modified [^\n]*(?:\n[^\n]*){1,4}?Text\("Created "#
        #expect(text.matches(of: try Regex(helper)).count == 1)
        #expect(text.matches(of: try Regex(#"footer: \{(?:\n[^\n]*){1,4}?datesFooter\(detail\)"#)).count == 3)
    }

    @Test("The dates go under the last section shown")
    func lastSection() throws {
        let entry = Entry(uuid: UUID(), tags: "a", fields: [EntryField(key: "Title", value: .plain("T"))])
        #expect(EntryDetailView.lastSection(EntryDetail(entry)) == .tags)
        let full = Entry(uuid: UUID(), fields: ["Title", "UserName", "Password", "URL", "Notes"].map {
            EntryField(key: $0, value: .plain("x"))
        })
        #expect(EntryDetailView.lastSection(EntryDetail(full)) == .fields)
        let some = Entry(uuid: UUID(), fields: [EntryField(key: "UserName", value: .plain("x"))])
        #expect(EntryDetailView.lastSection(EntryDetail(some)) == .empty)
    }

    static func database() throws -> Database {
        try DatabaseOpener.openDatabase(
            DatabaseOpenerTests.fixture("keepassxc-2.7.6/password.kdbx"), password: DatabaseOpenerTests.password(),
            options: DatabaseOpener.options())
    }

    static func outline() throws -> DatabaseOutline {
        DatabaseOutline(database: try database())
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
        let masked = Dictionary(uniqueKeysWithValues: detail.fields.map { ($0.key, $0.isMasked) })
        #expect(masked == ["UserName": false, "Password": true, "URL": false, "Notes": false, "Recovery code": true])
    }

    /// An entry built in the test (the engine's model), for cases no fixture holds.
    static func entry(_ fields: [(String, EntryValue)]) -> Entry {
        var entry = Entry(uuid: UUID())
        entry.fields = fields.map { EntryField(key: $0.0, value: $0.1) }
        return entry
    }

    @Test("A standard field the file protects (user name, URL, notes) is masked too; empty ones are not listed")
    func protectedStandardAndEmpty() {
        let detail = EntryDetail(Self.entry([
            ("Title", .plain("T")), ("UserName", .protected(SecretBytes(Array("hidden user".utf8)))),
            ("Password", .plain("")), ("URL", .plain("")), ("Notes", .protected(SecretBytes(Array("secret note".utf8))))
        ]))
        #expect(detail.fields.map(\.key) == ["UserName", "Notes"], "filled on top")
        #expect(detail.emptyStandard == ["Password", "URL"], "empty password and URL in the empty group")
        #expect(detail.fields.allSatisfy { $0.isMasked })
        let notText = EntryDetail(Self.entry([("Password", .protected(SecretBytes([0xFF, 0xFE])))]))
        #expect(notText.fields.map(\.key) == ["Password"], "a password that is not UTF-8 is listed (masked)")
        #expect(notText.fields.first?.text == nil)
        #expect(detail.fields.first { $0.key == "Notes" }?.kind == .notes, "kind kept: notes stay multi-line")
    }

    @Test("Repeated keys get distinct rows; only one-time-password fields (EntryField.isOneTimePassword) are left out")
    func duplicatesAndOTPNames() {
        let detail = EntryDetail(Self.entry([
            ("Dup", .plain("a")), ("Dup", .plain("b")), ("TOTP Seed", .plain("s")), ("TOTP backup codes", .plain("c")),
            ("TimeOtp-Secret-Base32", .plain("x")), ("otp", .plain("y"))
        ]))
        #expect(detail.fields.map(\.key) == ["Dup", "Dup", "TOTP backup codes"])
        #expect(Set(detail.fields.map(\.id)).count == detail.fields.count)
    }

    @Test("HOTP fields (HmacOtp-*) and the legacy TOTP Settings are hidden too, until LOT-025 part 2 shows a code")
    func hotpAndSettingsHidden() {
        let detail = EntryDetail(Self.entry([
            ("HmacOtp-Secret-Base32", .plain("x")), ("HmacOtp-Counter", .plain("3")), ("TOTP Settings", .plain("30;6")),
            ("Kept", .plain("k"))
        ]))
        #expect(detail.fields.map(\.key) == ["Kept"])
    }

    @Test("An entry in a sub-group or in the recycle bin is found by the session")
    func nestedEntries() throws {
        let outline = try Self.outline()
        // keepassxc-2.7.6 MANIFEST: groups Banking and Banking/Nested hold entries.
        let nested = try #require(outline.groups.flatMap { [$0] + $0.groups }.flatMap(\.entries).first)
        #expect(outline.entry(nested.id)?.title == nested.title)
        #expect(outline.entry(UUID()) == nil)
        // keepassxc-2.7.10/MANIFEST.md: the recycle bin "Corbeille" holds "Old login".
        let binVault = try RecycleBinOutlineTests.open()
        let old = try #require(binVault.recycleBin?.entries.first)
        #expect(binVault.entry(old.id)?.title == "Old login")
    }

    @Test("Locking from the vault screen's toolbar (the unlock model directly) pops the entry screen too")
    func toolbarLockPops() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let database = try Self.database()
        let outline = DatabaseOutline(database: database)
        let session = VaultSession(
            vaults: VaultsModelTests.patient(sandbox.store), unlock: UnlockModel { _, _ in .success(.inMemory(database)) })
        session.picked(try sandbox.file("A.kdbx"))
        await VaultSessionTests.unlockAndWait(session)
        let entry = try #require(outline.entries.first)
        session.path.append(.entry(entry.id))
        session.unlock.lock()
        session.unlockChanged()  // what RootView's onChange(of: phase) does
        #expect(session.path == [.vault])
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
    func openableURLs() throws {
        #expect(EntryDetail.openableURL("https://example.invalid/login")?.host() == "example.invalid")
        #expect(EntryDetail.openableURL("  http://example.invalid  ") != nil)
        #expect(EntryDetail.openableURL("HTTPS://EXAMPLE.INVALID") != nil)
        #expect(EntryDetail.openableURL("cmd://calc.exe") == nil)
        #expect(EntryDetail.openableURL("javascript:alert(1)") == nil)
        #expect(EntryDetail.openableURL("{REF:U@I:46C9B1FFBD4ABC4BBB260C6190BAD20C}") == nil)
        #expect(EntryDetail.openableURL("example.invalid") == nil)
        #expect(EntryDetail.openableURL("") == nil)
        #expect(EntryDetail.openableURL("https://") == nil, "no host")
        #expect(EntryDetail.openableURL("http:///path") == nil)
        #expect(EntryDetail.openableURL("https://apple.com@evil.example/login") == nil, "user part: looks like another site")
        #expect(EntryDetail.openableURL("https://user:pw@example.invalid/") == nil)
        #expect(EntryDetail.openableURL("https://example.invalid\\@evil.example/") == nil, "backslash")
        #expect(EntryDetail.openableURL("https://example.invalid/a\\b") == nil, "backslash anywhere")
        #expect(EntryDetail.openableURL("https://ex\u{0430}mple.com/") == nil, "look-alike (Cyrillic a): copied, not opened")
        #expect(EntryDetail.openableURL("https://example.com%00.evil.example/") == nil, "encoded byte in the host")
        let url = try #require(EntryDetail.openableURL("https://example.invalid/login"))
        #expect(EntryDetail.openHost(url) == "example.invalid", "the button names the host that opens")
        let withPort = try #require(EntryDetail.openableURL("https://example.invalid:8443/"))
        #expect(EntryDetail.openHost(withPort) == "example.invalid:8443")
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
        let database = try Self.database()
        let outline = DatabaseOutline(database: database)
        let session = VaultSession(
            vaults: VaultsModelTests.patient(sandbox.store),
            unlock: UnlockModel { _, _ in .success(.inMemory(database)) })
        session.picked(try sandbox.file("A.kdbx"))
        await VaultSessionTests.unlockAndWait(session)
        let entry = try #require(outline.entries.first { $0.title == "Sample login" })
        session.path.append(.entry(entry.id))
        #expect(session.path == [.vault, .entry(entry.id)])
        #expect(session.entryDetail(entry.id)?.title == "Sample login")
        session.deviceLocked()
        #expect(session.path == [.vault], "the lock itself pops the entry screen (not only the view's onChange)")
        #expect(session.entryDetail(entry.id) == nil, "nothing to show while locked")
    }

    @Test("Every standard field is listed: filled ones on top, empty ones in their own group (owner feedback F5, #127)")
    func emptyStandardFields() throws {
        #expect(try Self.sampleLogin().emptyStandard.isEmpty, "Sample login fills all four")
        // keepassxc-2.7.10/MANIFEST.md: "Kept" was made by `keepassxc-cli add` with no field given.
        let kept = try #require(RecycleBinOutlineTests.open().entries.first { $0.title == "Kept" })
        let detail = EntryDetail(kept.entry)
        #expect(detail.fields.isEmpty)
        #expect(detail.emptyStandard == ["UserName", "Password", "URL", "Notes"])
        let partial = EntryDetail(Self.entry([("Title", .plain("T")), ("URL", .plain("https://example.invalid")),
                                              ("Notes", .plain("")), ("Extra", .plain("x"))]))
        #expect(partial.fields.map(\.key) == ["URL", "Extra"], "filled standard, then custom")
        #expect(partial.emptyStandard == ["UserName", "Password", "Notes"], "missing or empty, in KeePass order")
    }

    @Test("White space only is empty; a non-UTF-8 value is filled")
    func whiteSpaceIsEmpty() {
        let detail = EntryDetail(Self.entry([("UserName", .plain("  \n")), ("Password", .protected(SecretBytes([0xFF])))]))
        #expect(detail.emptyStandard == ["UserName", "URL", "Notes"])
        #expect(detail.fields.map(\.key) == ["Password"])
        // A password, or a protected value, made of spaces is a secret: kept, masked, copyable.
        let spaces = EntryDetail(Self.entry([("Password", .plain("   ")), ("Notes", .protected(SecretBytes(Array("  ".utf8))))]))
        #expect(spaces.fields.map(\.key) == ["Password", "Notes"])
        #expect(spaces.fields.allSatisfy { $0.isMasked })
    }

    @Test("The filled rows' accent stands apart from the empty rows' default card in both appearances (review of #128)")
    func accentContrast() {
        // Default grouped cards (iOS): white in light, about 0.11 (28, 28, 30) in dark; the accent must differ the
        // owner's way: darker than white in light, brighter than the dark card in dark.
        // What the eye sees: the colour composited over the page (about 0.95 in light, black in dark).
        func white(_ color: Color, _ scheme: ColorScheme) -> Double {
            var environment = EnvironmentValues()
            environment.colorScheme = scheme
            let resolved = color.resolve(in: environment)
            let page = scheme == .dark ? 0.0 : 0.95
            let value = Double(resolved.red + resolved.green + resolved.blue) / 3
            return value * Double(resolved.opacity) + page * (1 - Double(resolved.opacity))
        }
        #expect(white(EntryDetailView.filledBackground(.light), .light) < 0.95)
        #expect(white(EntryDetailView.filledBackground(.dark), .dark) > 0.15)
    }
}
