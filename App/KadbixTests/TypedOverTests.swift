// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import SwiftUI
import Testing
#if os(iOS)
import UIKit
#endif
@testable import Kadbix

/// #217: iOS empties a secure field at the first key. The editor says that a hidden value was replaced, and puts it back.
@MainActor
@Suite("Editor: typing over a hidden value", .timeLimit(.minutes(1)))
struct TypedOverTests {
    static let password = EntryDraftFieldRef.standard(.password)

    static func editor() async throws -> EntryEditorModel {
        let editor = try EntryEditorTests.editor(try await EntryEditorTests.opened())
        editor.draft.password.text = "correct horse"
        return editor
    }

    @Test("Only a key that takes the rest away replaces a value", arguments: [
        ("abcde", "f", true), ("abcde", "", true), ("abcde", "a", true), ("abcde", "e", true), ("abcde", "xyz", true),
        ("abcde", "abcdef", false), ("abcde", "abcd", false), ("abcde", "abXcde", false), ("abcde", "acde", false),
        ("abcde", "abcde", false), ("", "a", false), ("", "pasted", false), ("aaaa", "aaaaa", false), ("aaaa", "aaa", false)
    ])
    func replaces(old: String, new: String, isReplaced: Bool) {
        #expect(TypedOver.replaces(new, old) == isReplaced)
    }

    @Test("Said and put back: the draft is as it was; typing on keeps the offer, and the value first lost")
    func putBack() async throws {
        let editor = try await Self.editor()
        #expect(!editor.isTypedOver(Self.password))
        editor.typed("x", inHidden: Self.password)
        #expect(editor.draft.password.text == "x" && editor.isTypedOver(Self.password))
        #expect(!editor.isTypedOver(.standard(.title)))
        editor.typed("xy", inHidden: Self.password)
        editor.putBack(Self.password)
        #expect(editor.draft.password.text == "correct horse" && !editor.isTypedOver(Self.password))
        editor.putBack(Self.password)
        #expect(editor.draft.password.text == "correct horse")
    }

    @Test("Replaced twice: the value typed in between comes back first, then the one before it")
    func twice() async throws {
        let editor = try await Self.editor()
        editor.typed("n", inHidden: Self.password)
        editor.typed("new value", inHidden: Self.password)
        editor.typed("z", inHidden: Self.password)
        editor.putBack(Self.password)
        #expect(editor.draft.password.text == "new value" && editor.isTypedOver(Self.password))
        editor.putBack(Self.password)
        #expect(editor.draft.password.text == "correct horse" && !editor.isTypedOver(Self.password))
    }

    @Test("The old value typed again, or a generated one: nothing to put back")
    func settled() async throws {
        let editor = try await Self.editor()
        editor.typed("c", inHidden: Self.password)
        editor.typed("correct horse", inHidden: Self.password)
        #expect(!editor.isTypedOver(Self.password))
        editor.typed("c", inHidden: Self.password)
        editor.usePassword("generated")
        #expect(!editor.isTypedOver(Self.password))
    }

    @Test("A protected custom field too, each for itself; one that was deleted has nothing")
    func customField() async throws {
        let editor = try await Self.editor()
        for key in ["PIN", "Code"] {
            editor.draft.customFields.append(EntryDraft.CustomField(key: key, text: "\(key) 1234", isProtected: true))
        }
        let ids = editor.draft.customFields.suffix(2).map(\.id)
        editor.typed("9", inHidden: .custom(ids[0]))
        #expect(editor.isTypedOver(.custom(ids[0])) && !editor.isTypedOver(.custom(ids[1])))
        editor.putBack(.custom(ids[0]))
        #expect(editor.draft.customFields.first { $0.id == ids[0] }?.text == "PIN 1234")
        editor.typed("9", inHidden: .custom(ids[1]))
        editor.draft.customFields.removeAll { $0.id == ids[1] }
        #expect(!editor.isTypedOver(.custom(ids[1])))
    }

    @Test("Done still saves what was typed, and nothing of the old value stays in the editor")
    func done() async throws {
        let editor = try await Self.editor()
        editor.typed("x", inHidden: Self.password)
        #expect(editor.canSave && editor.save())
        #expect(!editor.isTypedOver(Self.password))
    }

    #if os(iOS)
    static func secureFields(_ view: UIView) -> [UITextField] {
        ((view as? UITextField).map { $0.isSecureTextEntry ? [$0] : [] } ?? []) + view.subviews.flatMap(secureFields)
    }

    @Test("On screen: the system's own field, given a key once it has the focus, empties the value; the editor has it back")
    func onScreen() async throws {
        let editor = try await Self.editor()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: NavigationStack { EntryEditorView(model: editor) {} })
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        let field = try #require(Self.secureFields(window).first { $0.text == "correct horse" })
        #expect(field.becomeFirstResponder())
        field.insertText("x")
        #expect(editor.draft.password.text == "x", "what iOS does; if this fails, the notice has no reason to be any more")
        #expect(editor.isTypedOver(Self.password))
        editor.putBack(Self.password)
        for _ in 0..<50 where field.text != "correct horse" { try await Task.sleep(for: .milliseconds(20)) }
        #expect(field.text == "correct horse")
    }
    #endif
}
