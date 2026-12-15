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

    @Test("The copy and eye buttons name their field for VoiceOver, and the eye says whether the value is shown")
    func voiceOverLabels() throws {
        let views = Self.view.deletingLastPathComponent()
        let controls = try String(contentsOf: views.appending(path: "EntryValueControls.swift"), encoding: .utf8)
        #expect(controls.matches(of: try Regex(#"accessibilityLabel\(Text\("Copy \\\(name\)"\)\)"#)).count == 1)
        let eye = #"accessibilityLabel\(shown \? Text\("Hide \\\(name\)"\) : Text\("Show \\\(name\)"\)\)"#
        #expect(controls.matches(of: try Regex(eye)).count == 1)
        #expect(controls.matches(of: try Regex(#"accessibilityValue\(shown \? Text\("Shown"\) : Text\("Hidden"\)\)"#)).count == 1)
        // The symbols come from the design system.
        #expect(controls.matches(of: try Regex(#"KadbixSymbol\.copy\.name"#)).count == 1)
        #expect(controls.matches(of: try Regex(#"KadbixSymbol\.revealAction\(isShown: shown\)\.name"#)).count == 1)
        // The detail shows both buttons only where they apply, named after the row's label; the editor the eye.
        let detail = try String(contentsOf: Self.view, encoding: .utf8)
        #expect(detail.matches(of: try Regex(#"if field\.canReveal \{\s*RevealButton\("#)).count == 1)
        #expect(detail.matches(of: try Regex(#"if field\.canCopy \{\s*CopyButton\("#)).count == 1)
        let editor = try String(contentsOf: views.appending(path: "EntryEditorView.swift"), encoding: .utf8)
        #expect(editor.matches(of: try Regex(#"RevealButton\("#)).count == 1)
    }

    @Test("Both screens hide shown values through the shared lifetime: timer, disappearance, scene phase")
    func bothScreensUseLifetime() throws {
        let views = Self.view.deletingLastPathComponent()
        for screen in ["EntryDetailView.swift", "EntryEditorView.swift"] {
            let text = try String(contentsOf: views.appending(path: screen), encoding: .utf8)
            #expect(text.matches(of: try Regex(#"\.revealLifetime\(\$reveal\)"#)).count == 1, "\(screen)")
            #expect(text.matches(of: try Regex(#"Set<"#)).isEmpty, "\(screen): no reveal set left beside the state")
        }
        let detail = try String(contentsOf: Self.view, encoding: .utf8)
        #expect(detail.matches(of: try Regex(#"onChange\(of: detail == nil\)"#)).count == 1, "the lock hides")
    }
}
