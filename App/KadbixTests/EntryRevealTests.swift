// SPDX-License-Identifier: MPL-2.0
import Foundation
import SwiftUI
import Testing
@testable import KDBXKit
@testable import Kadbix

/// #167 (owner feedback F24): each filled field of an entry has a copy button, and a hidden one an eye button; the
/// reveal mode is a stored choice (temporary 30 s by default, docs/DECISIONS.md `entry.reveal_default`); shown values
/// hide again when the app leaves the foreground. The state machine itself is tested in the engine (`RevealStateTests`).
@MainActor
@Suite("Entry copy and reveal", .timeLimit(.minutes(1)))
struct EntryRevealTests {
    static let view = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Kadbix/Views/EntryDetailView.swift")

    // MARK: Stored mode

    @Test("No stored mode: temporary")
    func missingMode() throws {
        #expect(RevealMode.stored(in: try GeneratorModelTests.defaults()) == .temporary)
    }

    @Test("A stored mode is read back", arguments: RevealMode.allCases)
    func storedMode(mode: RevealMode) throws {
        let defaults = try GeneratorModelTests.defaults()
        mode.store(in: defaults)
        #expect(RevealMode.stored(in: defaults) == mode)
    }

    @Test("An unknown or damaged stored mode reads as temporary")
    func unknownMode() throws {
        let values: [Any] = ["always", "Toggle", 1, true, Data("toggle".utf8), ["toggle"]]
        for value in values {
            let defaults = try GeneratorModelTests.defaults()
            defaults.set(value, forKey: RevealMode.key)
            #expect(RevealMode.stored(in: defaults) == .temporary, "\(value)")
        }
    }

    @Test("The eye button follows the stored mode: 30 s by default, no expiry in the toggle mode")
    func eyeFollowsStoredMode() throws {
        let defaults = try GeneratorModelTests.defaults()
        let now = ContinuousClock.now
        var state = RevealState<Int>()
        state.toggle(1, defaults: defaults, at: now)
        #expect(state.deadline == now.advanced(by: .seconds(30)))
        RevealMode.toggle.store(in: defaults)
        state.toggle(2, defaults: defaults, at: now)
        state.expire(at: now.advanced(by: .seconds(30)))
        #expect(!state.isShown(1))
        #expect(state.isShown(2))
    }

    // MARK: Scene phase

    @Test("Leaving the foreground (inactive, background) hides every value and leaves no timer; coming back shows none")
    func sceneHides() {
        for phase in [ScenePhase.inactive, .background] {
            let now = ContinuousClock.now
            var state = RevealState<Int>()
            state.toggle(1, mode: .temporary, at: now)
            state.toggle(2, mode: .toggle, at: now)
            state.sceneChanged(to: phase)
            #expect(!state.isAnyShown, "\(phase)")
            #expect(state.deadline == nil, "\(phase)")
            state.sceneChanged(to: .active)
            #expect(!state.isAnyShown, "\(phase)")
        }
    }

    @Test("The scene staying active hides nothing")
    func activeKeeps() {
        var state = RevealState<Int>()
        state.toggle(1, mode: .toggle, at: .now)
        state.sceneChanged(to: .active)
        #expect(state.isShown(1))
    }

    // MARK: Buttons

    @Test("A filled text field has a copy button; a hidden one an eye button too; an empty or non-text value neither")
    func buttonsByValue() {
        let detail = EntryDetail(EntryDetailTests.entry([
            ("UserName", .plain("alice")), ("Password", .protected(SecretBytes(Array("pw".utf8)))),
            ("Empty custom", .plain("")), ("Empty secret", .protected(SecretBytes([]))),
            ("Binary", .protected(SecretBytes([0xFF, 0xFE])))
        ]))
        let byKey = Dictionary(uniqueKeysWithValues: detail.fields.map { ($0.key, $0) })
        #expect(byKey["UserName"]?.canCopy == true)
        #expect(byKey["UserName"]?.canReveal == false, "not hidden: nothing to reveal")
        #expect(byKey["Password"]?.canCopy == true)
        #expect(byKey["Password"]?.canReveal == true)
        for key in ["Empty custom", "Empty secret", "Binary"] {
            #expect(byKey[key]?.canCopy == false, "\(key)")
            #expect(byKey[key]?.canReveal == false, "\(key)")
        }
    }

    @Test("An empty value reads \"Empty\", protected or not; a secret with text and a non-text value stay masked until shown")
    func displayByValue() {
        let detail = EntryDetail(EntryDetailTests.entry([
            ("Password", .protected(SecretBytes(Array("pw".utf8)))), ("Empty secret", .protected(SecretBytes([]))),
            ("Empty custom", .plain("")), ("Binary", .protected(SecretBytes([0xFF, 0xFE]))), ("Plain", .plain("x"))
        ]))
        let byKey = Dictionary(uniqueKeysWithValues: detail.fields.map { ($0.key, $0) })
        // CodeRabbit on #216: an empty protected custom field showed "Hidden" dots and, with no eye, could not be seen.
        #expect(byKey["Empty secret"]?.display(revealed: false) == .empty)
        #expect(byKey["Empty secret"]?.display(revealed: true) == .empty)
        #expect(byKey["Empty custom"]?.display(revealed: false) == .empty)
        #expect(byKey["Password"]?.display(revealed: false) == .masked)
        #expect(byKey["Password"]?.display(revealed: true) == .clear("pw"))
        #expect(byKey["Binary"]?.display(revealed: false) == .masked)
        #expect(byKey["Binary"]?.display(revealed: true) == .masked, "nothing of a non-text value is ever shown")
        #expect(byKey["Plain"]?.display(revealed: false) == .clear("x"))
    }

    @Test("The copy action hands the value, the time and the settings that hold the lifetime to the secure pasteboard")
    func copyThroughPasteboard() throws {
        let detail = EntryDetail(EntryDetailTests.entry([("Password", .protected(SecretBytes(Array("pw".utf8))))]))
        let field = try #require(detail.fields.first)
        let defaults = try GeneratorModelTests.defaults()
        let now = Date(timeIntervalSince1970: 1_000)
        var calls: [PasteboardCall] = []
        let copied = EntryDetailView.copy(field, now: now, defaults: defaults) { value, date, store in
            calls.append(PasteboardCall(value: value, now: date, defaults: store))
            return true
        }
        #expect(copied)
        #expect(calls.count == 1)
        #expect(calls.first?.value == "pw")
        #expect(calls.first?.now == now)
        #expect(calls.first?.defaults === defaults, "the lifetime is read from these settings (security.clipboard_lifetime)")
    }

    /// What the copy action hands to the secure pasteboard.
    struct PasteboardCall {
        let value: String
        let now: Date
        let defaults: UserDefaults
    }

    @Test("A pasteboard that refuses, or a value that is not text: nothing copied, no crash")
    func copyFails() throws {
        let detail = EntryDetail(EntryDetailTests.entry([
            ("UserName", .plain("alice")), ("Binary", .protected(SecretBytes([0xFF, 0xFE])))
        ]))
        let defaults = try GeneratorModelTests.defaults()
        var calls = 0
        let refused = EntryDetailView.copy(try #require(detail.fields.first), defaults: defaults) { _, _, _ in
            calls += 1
            return false
        }
        #expect(!refused)
        let binary = EntryDetailView.copy(try #require(detail.fields.last), defaults: defaults) { _, _, _ in
            calls += 1
            return true
        }
        #expect(!binary)
        let emptyDetail = EntryDetail(EntryDetailTests.entry([("Empty custom", .plain(""))]))
        let empty = EntryDetailView.copy(try #require(emptyDetail.fields.first), defaults: defaults) { _, _, _ in
            calls += 1
            return true
        }
        #expect(!empty)
        #expect(calls == 1, "a value that is not text, or an empty one, never reaches the pasteboard")
    }

    #if os(iOS)
    @Test("The real copy goes through SecurePasteboard with the stored lifetime: 200 s ago, 2 min has expired it")
    func copyUsesStoredLifetime() throws {
        // Same observed simulator behaviour as `ClipboardLifetimeTests.copyUsesStoredChoice`.
        let value = "test-\(UUID().uuidString)"
        let detail = EntryDetail(EntryDetailTests.entry([("Password", .protected(SecretBytes(Array(value.utf8))))]))
        let field = try #require(detail.fields.first)
        let defaults = try GeneratorModelTests.defaults()
        let past = Date.now.addingTimeInterval(-200)
        ClipboardLifetime.fiveMinutes.store(in: defaults)
        #expect(EntryDetailView.copy(field, now: past, defaults: defaults))
        #expect(UIPasteboard.general.string == value)
        ClipboardLifetime.twoMinutes.store(in: defaults)
        #expect(EntryDetailView.copy(field, now: past, defaults: defaults))
        #expect(UIPasteboard.general.string == nil)
        UIPasteboard.general.items = []
    }
    #endif

    // MARK: Sources

    /// A line of a screen that must be there, as written: deleting it turns the test red (review round 1 of #216).
    struct Wiring {
        let file: String
        let pattern: String
        let count: Int
        let why: String
    }

    static let wiring: [Wiring] = [
        // The buttons: VoiceOver names the field, the eye says whether the value is shown; symbols from the design system.
        Wiring(file: "EntryValueControls.swift", pattern: #"accessibilityLabel\(Text\("Copy \\\(name\)"\)\)"#, count: 1,
               why: "copy button label"),
        Wiring(file: "EntryValueControls.swift",
               pattern: #"accessibilityLabel\(shown \? Text\("Hide \\\(name\)"\) : Text\("Show \\\(name\)"\)\)"#, count: 1,
               why: "eye button label"),
        Wiring(file: "EntryValueControls.swift", pattern: #"accessibilityValue\(shown \? Text\("Shown"\) : Text\("Hidden"\)\)"#,
               count: 1, why: "eye button state"),
        Wiring(file: "EntryValueControls.swift", pattern: #"KadbixSymbol\.copy\.name"#, count: 1, why: "copy symbol"),
        Wiring(file: "EntryValueControls.swift", pattern: #"KadbixSymbol\.revealAction\(isShown: shown\)\.name"#, count: 1,
               why: "eye symbol"),
        // The hiding: the timer waits and expires, the screen going and the scene leaving hide all.
        Wiring(file: "EntryValueControls.swift",
               pattern: #"\.task\(id: TimerID\(deadline: state\.deadline, spared: spared\)\) \{\s*if let instant = await "#
                   + #"RevealState<Key>\.waitForDeadline\(state\.deadline, clock: ContinuousClock\(\)\) \{\s*"#
                   + #"guard !Task\.isCancelled else \{ return \}\s*state\.expire\(at: instant, sparing: spared\)"#, count: 1,
               why: "the timer, which expires nothing once cancelled"),
        Wiring(file: "EntryValueControls.swift", pattern: #"modifier\(RevealLifetime\(state: state, spared: spared\)\)"#, count: 1,
               why: "the spared value reaches the timer"),
        Wiring(file: "EntryValueControls.swift", pattern: #"\.onDisappear \{ state\.hideAll\(\) \}"#, count: 1,
               why: "hidden when the screen goes"),
        Wiring(file: "EntryValueControls.swift", pattern: #"\.onChange\(of: scenePhase\) \{ state\.sceneChanged\(to: scenePhase\) \}"#,
               count: 1, why: "hidden when the app leaves the foreground"),
        // The detail: its buttons, wired to their actions and only where they apply; the lock and Edit hide all.
        Wiring(file: "EntryDetailView.swift",
               pattern: #"if field\.canReveal \{\s*RevealButton\(shown: reveal\.isShown\(field\.id\), name: label\(field\)\) "#
                   + #"\{ reveal\.toggle\(field\.id\) \}"#, count: 1, why: "detail eye button"),
        Wiring(file: "EntryDetailView.swift",
               pattern: #"if field\.canCopy \{\s*CopyButton\(name: label\(field\), isCopied: isCopied\(field\)\) \{ copy\(field\) \}"#,
               count: 1, why: "detail copy button"),
        Wiring(file: "EntryDetailView.swift",
               pattern: #"if field\.canCopy \{\s*// A tap on the value copies it[^\n]*\n\s*Button \{\s*copy\(field\)"#, count: 1,
               why: "the tap copies only a value with text"),
        Wiring(file: "EntryDetailView.swift", pattern: #"if field\.canCopy \{\s*Button\("Copy", "#, count: 1,
               why: "the menu copies only a value with text"),
        Wiring(file: "EntryDetailView.swift", pattern: #"\.revealLifetime\(\$reveal\)"#, count: 1, why: "detail lifetime"),
        Wiring(file: "EntryDetailView.swift", pattern: #"\.onChange\(of: detail == nil\) \{ if detail == nil \{ reveal\.hideAll\(\) \} \}"#,
               count: 1, why: "hidden on lock"),
        Wiring(file: "EntryDetailView.swift", pattern: #"Button\("Edit"\) \{\s*reveal\.hideAll\(\)"#, count: 1,
               why: "hidden on Edit"),
        // The editor: the same eye and lifetime, the focused value spared.
        Wiring(file: "EntryEditorView.swift",
               pattern: #"RevealButton\(shown: reveal\.isShown\(key\), name: name\) \{ reveal\.toggle\(key\) \}"#, count: 1,
               why: "editor eye button"),
        Wiring(file: "EntryEditorView.swift", pattern: #"\.revealLifetime\(\$reveal, sparing: editing\)"#, count: 1,
               why: "editor lifetime, focused value spared"),
        Wiring(file: "EntryEditorView.swift", pattern: #"\.focused\(\$editing, equals: reveal\)"#, count: 3,
               why: "each text input reports its focus"),
        Wiring(file: "EntryEditorView.swift",
               pattern: #"\.onChange\(of: text\.wrappedValue\) \{ self\.reveal\.edited\(reveal, at: \.now\) \}"#, count: 1,
               why: "each edit is reported, so a focused value is spared only while edited"),
        // One-time-password secrets (#26): an eye button even when stored in clear, locked while hidden, never in a
        // secure field; a new one is shown from its first character.
        Wiring(file: "EntryEditorView.swift",
               pattern: #"if field\.hidesValue \{ revealButton\(\.custom\(field\.id\), name: name\) \}"#, count: 1,
               why: "a hidden custom field has its eye button"),
        Wiring(file: "EntryEditorView.swift",
               pattern: #"else if field\.isLocked\(shown: reveal\.isShown\(\.custom\(field\.id\)\)\) \{\s*lockedSeed\("#,
               count: 1, why: "a hidden seed that holds a value has no text field"),
        Wiring(file: "EntryEditorView.swift",
               pattern: #"text: customText\(\$field\),\s*secure: field\.hidesValue && !field\.isOneTimePasswordSecret, "#,
               count: 1, why: "a seed is never in a secure field"),
        Wiring(file: "EntryEditorView.swift",
               pattern: #"isOneTimePasswordSecret, !text\.isEmpty \{ reveal\.showWhileTyped\(key, at: \.now\) \}"#,
               count: 1, why: "a new seed is shown while typed, always for 30 s"),
        // The value as `display(revealed:)` says: "Empty" (the existing key), dots, or the text.
        Wiring(file: "EntryDetailView.swift", pattern: #"switch field\.display\(revealed: reveal\.isShown\(field\.id\)\) \{"#, count: 1,
               why: "the detail shows what the model decides"),
        Wiring(file: "EntryDetailView.swift", pattern: #"case \.empty:\s*Text\("Empty"\)\.foregroundStyle\(\.tertiary\)"#, count: 1,
               why: "an empty value reads Empty"),
        // The Settings row (#167 after #199): the stored mode, read when the screen opens and written on each change,
        // through `RevealMode.stored(in:)` and `store(in:)`, the API the eye button reads at each tap.
        Wiring(file: "SettingsView.swift",
               pattern: #"Picker\("Reveal Hidden Values", selection: \$revealMode\) \{\s*"#
                   + #"Text\("Show for 30 Seconds"\)\.tag\(RevealMode\.temporary\)\s*"#
                   + #"Text\("Show Until Hidden"\)\.tag\(RevealMode\.toggle\)\s*\}"#, count: 1,
               why: "the reveal mode row, its two choices"),
        Wiring(file: "SettingsView.swift", pattern: #"_revealMode = State\(initialValue: RevealMode\.stored\(in: defaults\)\)"#,
               count: 1, why: "the row shows the stored mode"),
        Wiring(file: "SettingsView.swift", pattern: #"\.onChange\(of: revealMode\) \{ _, mode in mode\.store\(in: defaults\) \}"#,
               count: 1, why: "the row stores the chosen mode"),
        // No reveal set left beside the state.
        Wiring(file: "EntryDetailView.swift", pattern: #"Set<"#, count: 0, why: "detail: no reveal set"),
        Wiring(file: "EntryEditorView.swift", pattern: #"Set<"#, count: 0, why: "editor: no reveal set")
    ]

    @Test("Buttons and the Settings mode row wired; values hidden on time, on lock, on Edit, when the screen goes, in the background")
    func wiringInSources() throws {
        let views = Self.view.deletingLastPathComponent()
        for line in Self.wiring {
            let text = try String(contentsOf: views.appending(path: line.file), encoding: .utf8)
            #expect(text.matches(of: try Regex(line.pattern)).count == line.count, "\(line.file): \(line.why)")
        }
    }
}
