// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// One-time-password fields through the entry editor's draft and the write protocol (LOT-017 with LOT-040 and LOT-041):
/// an edit of something else keeps them byte for byte, protection and history included (lesson K4).
@Suite("One-time passwords through an edit and a save")
struct OTPEditSaveTests {
    /// The fields of one convention as a file holds them, spelling and white space included, and the code at 59 s.
    struct Stored: Sendable, CustomTestStringConvertible {
        let name: String
        let fields: [EntryField]
        let code: String
        var testDescription: String { name }

        init(_ name: String, code: String, _ fields: [(String, EntryValue)]) {
            self.name = name
            self.code = code
            self.fields = fields.map { EntryField(key: $0.0, value: $0.1) }
        }
    }

    // Codes: RFC 6238 Appendix B (59 s, SHA-1, 8 digits) and RFC 4226 Appendix D (count 9).
    static let conventions = [
        Stored("otp URI, protected", code: "94287082", [
            ("otp", .secret("otpauth://totp/Team #2:alice smith?SECRET=\(Seed.base32)&digits=8&x=%C3%A9\n"))
        ]),
        Stored("otp URI, stored in clear", code: "94287082", [
            ("otp", .plain("otpauth://totp/a?secret=\(Seed.base32)&digits=8"))
        ]),
        Stored("TimeOtp-*", code: "94287082", [
            ("TimeOtp-Secret-Base32", .secret(" \(Seed.base32.lowercased()) ")),
            ("TimeOtp-Length", .plain("8\r\n")), ("TimeOtp-Period", .plain(" 30")),
            ("TimeOtp-Algorithm", .plain("HMAC-SHA-1 "))
        ]),
        Stored("HmacOtp-*", code: "520489", [
            ("HmacOtp-Secret", .plain(Seed.ascii)), ("HmacOtp-Counter", .plain("9"))
        ]),
        Stored("legacy TOTP Seed and Settings", code: "94287082", [
            ("TOTP Seed", .plain("\(Seed.base32Half) \(Seed.base32Half)")), ("TOTP Settings", .secret("30;8"))
        ])
    ]

    /// Keys, protection and exact bytes of the one-time-password fields, in order.
    static func image(_ entry: Entry) -> [String] {
        entry.fields.filter { EntryField.isOneTimePassword($0.key) }
            .map { "\($0.key)|\($0.value.isProtected)|\(Array(($0.value.text ?? "").utf8))" }
    }

    @Test("Another field edited, saved, reopened: same keys, bytes, protection and code, in the entry and its history",
          arguments: conventions)
    func keptThroughEditAndSave(_ stored: Stored) throws {
        let vault = try VaultWriterTests.Opened()
        var database = try KDBXDatabase.open(vault.original, key: vault.key, options: .tests())
        let fields = [EntryField(key: "Title", value: .plain("Login")), EntryField(key: "Password", value: .secret("old"))]
        let entry = Entry(uuid: UUID(), fields: fields + stored.fields)
        try database.add(entry, to: database.root.uuid, now: EntryDraftTests.earlier)
        let before = Self.image(entry)
        #expect(before.count == stored.fields.count)

        var draft = try #require(EntryDraft(editing: entry.uuid, in: database))
        #expect(!draft.hasChanges)
        draft.password.text = "new"
        #expect(try draft.apply(to: &database, now: EntryDraftTests.now))
        _ = try vault.save(database)

        let reopened = try #require(try KDBXDatabase.open(vault.file.contents, key: vault.key, options: .tests()).entry(entry.uuid))
        #expect(reopened.field("Password")?.value.text == "new")
        #expect(Self.image(reopened) == before)
        #expect(try OTPConfiguration(reopened)?.code(unixTime: 59) == stored.code)
        let previous = try #require(reopened.history.last)
        #expect(Self.image(previous) == before)
        #expect(try OTPConfiguration(previous)?.code(unixTime: 59) == stored.code)
    }

    @Test("The editor hides a one-time-password secret the file stores in clear, without protecting it in the file")
    func secretHiddenInEditor() throws {
        var fixture = EntryDraftTests.fixture()
        var entry = try #require(fixture.database.entry(fixture.entry))
        entry.fields += [
            EntryField(key: "otp", value: .plain("otpauth://totp/a?secret=\(Seed.base32)")),
            EntryField(key: "TimeOtp-Period", value: .plain("30"))
        ]
        try fixture.database.update(entry, now: EntryDraftTests.earlier)
        let draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        let hidden = draft.customFields.filter(\.hidesValue).map(\.key)
        #expect(hidden == ["PIN", "otp"], "the protected field and the seed; not the plain field nor the period")
        #expect(draft.customFields.first { $0.key == "otp" }?.isProtected == false)
        #expect(!draft.hasChanges)
    }

    @Test("A hidden one-time-password secret that holds a value is locked, protected or not; no other field ever is")
    func secretLockedWhileHidden() {
        func field(_ key: String, _ text: String, protected: Bool) -> EntryDraft.CustomField {
            EntryDraft.CustomField(key: key, text: text, isProtected: protected)
        }
        for isProtected in [true, false] {
            for key in ["otp", "TOTP Seed", "TimeOtp-Secret-Base32", "HmacOtp-Secret"] {
                #expect(field(key, "stored", protected: isProtected).isLocked(shown: false), "\(key)")
                #expect(!field(key, "stored", protected: isProtected).isLocked(shown: true), "\(key)")
                #expect(!field(key, "", protected: isProtected).isLocked(shown: false), "\(key): a new secret is typed")
            }
            for key in ["TimeOtp-Period", "PIN"] {
                #expect(!field(key, "1", protected: isProtected).isLocked(shown: false), "\(key)")
            }
        }
    }

    @Test("A stored seed stays hidden and locked under another name: a stray key in the name does not show it")
    func renamedSeedStaysHidden() throws {
        var fixture = EntryDraftTests.fixture()
        var entry = try #require(fixture.database.entry(fixture.entry))
        entry.fields += [
            EntryField(key: "otp", value: .plain("stored")), EntryField(key: "TimeOtp-Period", value: .plain("30"))
        ]
        try fixture.database.update(entry, now: EntryDraftTests.earlier)
        var draft = try #require(EntryDraft(editing: fixture.entry, in: fixture.database))
        let seed = try #require(draft.customFields.firstIndex { $0.key == "otp" })
        draft.customFields[seed].key = "otpx"
        #expect(draft.customFields[seed].hidesValue)
        #expect(draft.customFields[seed].isLocked(shown: false))
        #expect(!draft.customFields[seed].isLocked(shown: true), "its eye button still shows it")
        #expect(!draft.customFields[seed].isProtected, "what the file gets does not change")
        let setting = try #require(draft.customFields.firstIndex { $0.key == "TimeOtp-Period" })
        draft.customFields[setting].key = "TimeOtp-Periodx"
        #expect(!draft.customFields[setting].hidesValue, "a setting was never hidden")
    }
}
