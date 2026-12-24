// SPDX-License-Identifier: MPL-2.0
import Foundation
import SwiftUI
import Testing
@testable import KDBXKit
@testable import Kadbix

/// LOT-025 part 2 (#34): the one-time code on the entry screen. The code, its groups and its countdown are the engine's
/// (`OneTimeCodeTests`); here, where the row sits, what a tap copies, when it hides, and what it says without a code.
/// Seeds and codes: RFC 4226 and RFC 6238, from the engine's Fixtures/vectors/otp.json.
@MainActor
@Suite("One-time code row", .timeLimit(.minutes(1)))
struct OneTimeCodeRowTests {
    /// RFC 4226 Appendix D's secret, as the fixtures hold it.
    static func seed(_ key: String = "ascii") throws -> String {
        try #require(DatabaseOpenerTests.vectors("otp").first { $0["id"] == "test-values" }?[key])
    }

    static func detail(_ fields: [(String, String)]) -> EntryDetail {
        EntryDetail(EntryDetailTests.entry(fields.map { ($0.0, .plain($0.1)) }))
    }

    @Test("One row for the code, from the KeePassXC fixture: the otp URI, then the TimeOtp-* entry (codes from OTPFixtureTests)")
    func fixtureCodes() throws {
        let date = Date(timeIntervalSince1970: 1_111_111_109)
        let expected = ["Sample login": "071271", "KeePass TOTP fields": "83444909"]
        func entries(_ group: DatabaseOutline) -> [DatabaseOutline.EntryRow] { group.entries + group.groups.flatMap(entries) }
        var found: [String: String] = [:]
        for row in entries(try EntryDetailTests.outline()) {
            guard case .code(let current) = EntryDetail(row.entry).oneTimeCode?.display(at: date) else { continue }
            found[row.title] = current.digits
        }
        #expect(found == expected)
    }

    @Test("The code sits under the user name and the password, above the other fields; each field is still there once")
    func position() throws {
        let seed = try Self.seed()
        let all = Self.detail([("Notes", "n"), ("Password", "p"), ("TimeOtp-Secret", seed), ("Extra", "e"), ("UserName", "u")])
        #expect(all.fieldsBeforeCode.map(\.key) == ["UserName", "Password"])
        #expect(all.fieldsAfterCode.map(\.key) == ["Notes", "Extra"])
        let noPassword = Self.detail([("URL", "https://example.invalid"), ("TimeOtp-Secret", seed), ("UserName", "u")])
        #expect(noPassword.fieldsBeforeCode.map(\.key) == ["UserName"])
        #expect(noPassword.fieldsAfterCode.map(\.key) == ["URL"])
        let only = Self.detail([("TimeOtp-Secret", seed)])
        #expect(only.fields.isEmpty && only.oneTimeCode != nil)
        #expect(only.fieldsBeforeCode.isEmpty && only.fieldsAfterCode.isEmpty)
        #expect(EntryDetailView.lastSection(only) == .empty, "the empty standard fields follow")
        #expect(Self.detail([("UserName", "u"), ("Password", "p")]).oneTimeCode == nil)
    }

    @Test("A custom field named like a standard one's group does not move the code: only the standard rows count")
    func customFieldBelow() throws {
        let detail = Self.detail([("Extra", "e"), ("TimeOtp-Secret", try Self.seed())])
        #expect(detail.fieldsBeforeCode.isEmpty)
        #expect(detail.fieldsAfterCode.map(\.key) == ["Extra"])
    }

    @Test("A tap copies the code valid at that moment, digits only, through the secure pasteboard with its settings")
    func copyAtTap() throws {
        let code = try #require(Self.detail([("TimeOtp-Secret", try Self.seed())]).oneTimeCode)
        let defaults = try GeneratorModelTests.defaults()
        var calls: [EntryRevealTests.PasteboardCall] = []
        // RFC 4226 Appendix D, counts 1 and 2: the two sides of a change of code.
        for (seconds, digits, step) in [(59.9, "287082", UInt64(1)), (60, "359152", 2)] {
            let now = Date(timeIntervalSince1970: seconds)
            let copied = OneTimeCodeRow.copy(code, now: now, defaults: defaults) { value, date, store in
                calls.append(.init(value: value, now: date, defaults: store))
                return true
            }
            #expect(copied == step)
            #expect(calls.last?.value == digits)
            #expect(calls.last?.now == now)
            #expect(calls.last?.defaults === defaults)
        }
        #expect(calls.count == 2)
    }

    @Test("Nothing copied, and no \"Copied\", when the pasteboard refuses or there is no code")
    func copyNothing() throws {
        let seed = try Self.seed()
        let defaults = try GeneratorModelTests.defaults()
        let now = Date(timeIntervalSince1970: 59)
        let code = try #require(Self.detail([("TimeOtp-Secret", seed)]).oneTimeCode)
        var refusals = 0
        let refused = OneTimeCodeRow.copy(code, now: now, defaults: defaults) { _, _, _ in
            refusals += 1
            return false
        }
        #expect(refused == nil)
        #expect(refusals == 1)
        for fields in [[("HmacOtp-Secret", seed)], [("TOTP Seed", "not base 32!")]] {
            let none = try #require(Self.detail(fields).oneTimeCode)
            let copied = OneTimeCodeRow.copy(none, now: now, defaults: defaults) { _, _, _ in
                Issue.record("nothing to copy")
                return true
            }
            #expect(copied == nil)
        }
    }

    @Test("A changed value ends every \"Copied\" mark: a field's text, its place, the seed, its settings; the same values keep it")
    func changedValues() throws {
        let seed = try Self.seed()
        let base = [("UserName", "u"), ("Extra", "e"), ("TimeOtp-Secret", seed)]
        let copyable = Self.detail(base).copyable
        #expect(copyable == Self.detail(base).copyable)
        let changed: [[(String, String)]] = [
            [("UserName", "v"), ("Extra", "e"), ("TimeOtp-Secret", seed)],
            [("UserName", "u"), ("Other", "e"), ("TimeOtp-Secret", seed)],
            [("UserName", "u"), ("New", "n"), ("Extra", "e"), ("TimeOtp-Secret", seed)],
            [("UserName", "u"), ("Extra", "e"), ("TimeOtp-Secret", try Self.seed("marker"))],
            base + [("TimeOtp-Length", "8")], [("UserName", "u"), ("Extra", "e")]
        ]
        for fields in changed { #expect(copyable != Self.detail(fields).copyable, "\(fields.map(\.0))") }
    }

    @Test("A field Kadbix does not read as a one-time password is listed like any other, with no code row for it")
    func unreadNameListed() throws {
        let detail = Self.detail([("TimeOtp-Note", "n")])
        #expect(detail.fields.map(\.key) == ["TimeOtp-Note"])
        #expect(detail.oneTimeCode == nil)
        let both = Self.detail([("TimeOtp-Note", "n"), ("TimeOtp-Secret", try Self.seed())])
        #expect(both.fields.map(\.key) == ["TimeOtp-Note"], "the seed is never listed")
        #expect(both.oneTimeCode != nil)
    }

    @Test("Hidden like every shown value as soon as the app is not active")
    func hiddenWhenNotActive() {
        #expect(OneTimeCodeRow.shows(in: .active))
        #expect(!OneTimeCodeRow.shows(in: .inactive))
        #expect(!OneTimeCodeRow.shows(in: .background))
    }

    @Test("Each reason has its own message, in the catalog in English and French")
    func messages() throws {
        let errors: [OTPError] = [.missingSecret, .ambiguousSecret, .invalidSecret, .invalidDigits, .invalidPeriod, .invalidCounter,
                                  .unsupportedAlgorithm, .unsupportedFormat, .invalidTime]
        let keys = errors.map { OneTimeCodeRow.message($0).key }
        #expect(Set(keys).count == errors.count)
        let catalog = try LocalizationTests.load()
        for key in keys {
            #expect(catalog.strings[key]?.localizations?["fr"]?.stringUnit?.value.isEmpty == false, "\(key)")
        }
    }

    @Test("The time left in words for VoiceOver, short on screen")
    func timeLeft() {
        let english = Locale(identifier: "en_US"), french = Locale(identifier: "fr_FR")
        #expect(OneTimeCodeRow.timeLeft(12, width: .wide, locale: english) == "12 seconds")
        #expect(OneTimeCodeRow.timeLeft(1, width: .wide, locale: english) == "1 second")
        #expect(OneTimeCodeRow.timeLeft(12, width: .wide, locale: french).contains("12"))
        #expect(OneTimeCodeRow.timeLeft(12, width: .wide, locale: french).hasSuffix("secondes"))
        #expect(OneTimeCodeRow.timeLeft(12, width: .narrow, locale: english) == "12s")
    }

    @Test("Neither the seed nor the code in a description or a dump of the detail")
    func noLeak() throws {
        let seed = try Self.seed("marker")
        let detail = Self.detail([("TimeOtp-Secret", seed)])
        // Drawn first, so the code is held when the texts are made.
        guard case .code(let current) = detail.oneTimeCode?.display(at: Date(timeIntervalSince1970: 59)) else {
            Issue.record("a code")
            return
        }
        var dumped = ""
        dump(detail, to: &dumped)
        dump(detail.copyable, to: &dumped)
        for text in ["\(detail)", String(reflecting: detail), "\(detail.copyable)", String(reflecting: detail.copyable), dumped] {
            #expect(!text.contains(seed))
            for code in [current.digits, current.grouped, current.spoken] { #expect(!text.contains(code)) }
        }
    }

    /// What the behaviour tests cannot reach without a screen; each line deleted turns this red (as `EntryRevealTests`).
    static let wiring: [EntryRevealTests.Wiring] = [
        .init(file: "OneTimeCodeRow.swift", pattern: #"TimelineView\(\.periodic\(from: Date\(timeIntervalSince1970: 0\), by: 1\)\)"#,
              count: 1, why: "redrawn on whole seconds of the clock, so at the change of code itself"),
        .init(file: "OneTimeCodeRow.swift", pattern: #"code\.display\(at: context\.date\)"#, count: 1, why: "the tick's own date"),
        .init(file: "OneTimeCodeRow.swift", pattern: #"if Self\.shows\(in: scenePhase\) \{"#, count: 1, why: "hidden when not active"),
        .init(file: "OneTimeCodeRow.swift", pattern: #"(withAnimation|\.animation\()"#, count: 0, why: "no motion to reduce"),
        .init(file: "OneTimeCodeRow.swift",
              pattern: #"Text\(verbatim: current\.grouped\)[^@]*?\.accessibilityLabel\(Text\(verbatim: current\.spoken\)\)"#,
              count: 1, why: "VoiceOver reads the digits one by one"),
        .init(file: "OneTimeCodeRow.swift", pattern: #"Self\.timeLeft\(current\.secondsRemaining, width: \.narrow\)"#, count: 1,
              why: "the seconds are written: the ring is never alone"),
        .init(file: "EntryDetailView.swift", pattern: #"if let code = detail\.oneTimeCode \{ codeRow\(code\) \}"#, count: 1,
              why: "the row"),
        .init(file: "EntryValueControls.swift",
              pattern: #"mark\.hidden\(\)\.overlay \{ if isCopied \{ mark \} \}"#, count: 1,
              why: "\"Copied\" keeps its room before the copy, so the row never changes height"),
        .init(file: "EntryValueControls.swift", pattern: #"\.opacity\(marksCopy \? 0 : 1\)\s*\.overlay \{"#, count: 1,
              why: "at the largest text sizes the check takes the copy symbol's place, in the same room"),
        .init(file: "EntryDetailView.swift", pattern: #"\.onChange\(of: detail\?\.copyable\) \{ copied = nil \}"#, count: 1,
              why: "no \"Copied\" next to a changed value"),
        .init(file: "EntryDetailView.swift", pattern: #"Button\("Edit"\) \{\s*reveal\.hideAll\(\)\s*copied = nil"#, count: 1,
              why: "nor once the editor opened"),
        .init(file: "EntryDetailView.swift", pattern: #"FieldCaption\("#, count: 1, why: "the fields' caption"),
        .init(file: "OneTimeCodeRow.swift", pattern: #"FieldCaption\("#, count: 1, why: "the same caption for the code"),
        .init(file: "EntryDetailView.swift", pattern: #"copied = OneTimeCodeRow\.copy\(code\)\.map"#, count: 1, why: "its copy")
    ]

    @Test("The row redraws at each whole second, hides when not active, and says its time in digits, with no animation")
    func wiringInSources() throws {
        let views = EntryRevealTests.view.deletingLastPathComponent()
        for line in Self.wiring {
            let text = try String(contentsOf: views.appending(path: line.file), encoding: .utf8)
            #expect(text.matches(of: try Regex(line.pattern)).count == line.count, "\(line.file): \(line.why)")
        }
    }
}
