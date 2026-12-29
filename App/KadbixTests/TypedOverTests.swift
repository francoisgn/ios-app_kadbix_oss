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

    /// A key in the hidden field, as `EntryEditorView` binds it.
    static func type(_ editor: EntryEditorModel, _ text: String, inHidden field: EntryDraftFieldRef) {
        editor.willType(text, inHidden: field)
        switch field {
        case .standard(let field): editor.draft[field].text = text
        case .custom(let id):
            guard let index = editor.draft.customFields.firstIndex(where: { $0.id == id }) else { return }
            editor.draft.customFields[index].text = text
        }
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
        Self.type(editor, "x", inHidden: Self.password)
        #expect(editor.draft.password.text == "x" && editor.isTypedOver(Self.password))
        #expect(!editor.isTypedOver(.standard(.title)))
        Self.type(editor, "xy", inHidden: Self.password)
        editor.putBack(Self.password)
        #expect(editor.draft.password.text == "correct horse" && !editor.isTypedOver(Self.password))
        editor.putBack(Self.password)
        #expect(editor.draft.password.text == "correct horse")
    }

    @Test("Replaced twice: the value typed in between comes back first, then the one before it")
    func twice() async throws {
        let editor = try await Self.editor()
        Self.type(editor, "n", inHidden: Self.password)
        Self.type(editor, "new value", inHidden: Self.password)
        Self.type(editor, "z", inHidden: Self.password)
        editor.putBack(Self.password)
        #expect(editor.draft.password.text == "new value" && editor.isTypedOver(Self.password))
        editor.putBack(Self.password)
        #expect(editor.draft.password.text == "correct horse" && !editor.isTypedOver(Self.password))
    }

    @Test("The old value typed again, or a generated one: nothing to put back")
    func settled() async throws {
        let editor = try await Self.editor()
        Self.type(editor, "c", inHidden: Self.password)
        Self.type(editor, "correct horse", inHidden: Self.password)
        #expect(!editor.isTypedOver(Self.password))
        Self.type(editor, "correct horses", inHidden: Self.password)
        #expect(!editor.isTypedOver(Self.password), "typing goes on: nothing is lost")
        Self.type(editor, "c", inHidden: Self.password)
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
        Self.type(editor, "9", inHidden: .custom(ids[0]))
        #expect(editor.isTypedOver(.custom(ids[0])) && !editor.isTypedOver(.custom(ids[1])))
        editor.putBack(.custom(ids[0]))
        #expect(editor.draft.customFields.first { $0.id == ids[0] }?.text == "PIN 1234")
        Self.type(editor, "x", inHidden: Self.password)
        Self.type(editor, "9", inHidden: .custom(ids[1]))
        Self.type(editor, "correct horse", inHidden: Self.password)
        #expect(editor.isTypedOver(.custom(ids[1])), "a value typed again in another field")
        editor.draft.customFields.removeAll { $0.id == ids[1] }
        #expect(!editor.isTypedOver(.custom(ids[1])))
    }

    @Test("Done still saves what was typed, and nothing of the old value stays in the editor")
    func done() async throws {
        let editor = try await Self.editor()
        Self.type(editor, "x", inHidden: Self.password)
        #expect(editor.canSave && editor.save())
        #expect(!editor.isTypedOver(Self.password))
    }

    @Test("The value typed in between, typed again once shown: it is not lost any more, and the one before it is offered")
    func typedAgainShown() async throws {
        let editor = try await Self.editor()
        for text in ["n", "new value", "z"] { Self.type(editor, text, inHidden: Self.password) }
        editor.draft.password.text = "new value"
        editor.typed(in: Self.password)
        #expect(editor.isTypedOver(Self.password))
        editor.draft.password.text = "new values"
        editor.typed(in: Self.password)
        editor.putBack(Self.password)
        #expect(editor.draft.password.text == "correct horse" && !editor.isTypedOver(Self.password))
    }

    @Test("The same letters written with other bytes are another value: the file and a site would take them as such")
    func otherBytes() async throws {
        let editor = try await Self.editor()
        editor.draft.password.text = "caf\u{E9} 1234"
        Self.type(editor, "c", inHidden: Self.password)
        Self.type(editor, "cafe\u{301} 1234", inHidden: Self.password)
        #expect(editor.isTypedOver(Self.password))
        editor.putBack(Self.password)
        #expect(Array(editor.draft.password.text.utf8) == Array("caf\u{E9} 1234".utf8))
    }

    @Test("A reload of the entry leaves nothing to put back: the value kept was of the draft that is gone")
    func reload() async throws {
        let unlock = try await EntryEditorTests.opened()
        let (first, second) = (try EntryEditorTests.editor(unlock), try EntryEditorTests.editor(unlock))
        second.draft.password.text = "correct horse"
        Self.type(second, "x", inHidden: Self.password)
        first.draft.title.text = "First"
        #expect(first.save() && !second.save() && second.notice == .changedElsewhere)
        #expect(!second.isTypedOver(Self.password))
    }

    @Test("VoiceOver is told once, when the value goes")
    func announced() async throws {
        let editor = try await Self.editor()
        var said: [String] = []
        editor.announce = { said.append($0) }
        for text in ["x", "xy", "x"] { Self.type(editor, text, inHidden: Self.password) }
        #expect(said == [String(localized: TypedOverNotice.message)])
    }

    #if os(iOS)
    static func secureFields(_ view: UIView) -> [UITextField] {
        ((view as? UITextField).map { $0.isSecureTextEntry ? [$0] : [] } ?? []) + view.subviews.flatMap(secureFields)
    }

    /// The height of the row that holds a view.
    static func rowHeight(_ view: UIView) -> CGFloat? {
        (view as? UICollectionViewCell)?.frame.height ?? view.superview.flatMap(rowHeight)
    }

    @Test("On screen, for each kind of field: one key empties the system's own field; its row grows for the notice until the value is back",
          arguments: ["Password", "User Name", "PIN"])
    func onScreen(name: String) async throws {
        let editor = try await Self.editor()
        editor.draft.userName.isProtected = true
        editor.draft.userName.text = "User Name 1234"
        editor.draft.password.text = "Password 1234"
        editor.draft.customFields = [EntryDraft.CustomField(key: "PIN", text: "PIN 1234", isProtected: true)]
        func texts() -> [String] { [editor.draft.userName.text, editor.draft.password.text] + editor.draft.customFields.map(\.text) }
        let before = texts()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: NavigationStack { EntryEditorView(model: editor) {} })
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        let field = try #require(Self.secureFields(window).first { $0.text == "\(name) 1234" })
        #expect(field.becomeFirstResponder())
        let height = try #require(Self.rowHeight(field))
        field.insertText("x")
        #expect(texts() != before, "what iOS does; if this fails, the notice has no reason to be any more")
        for _ in 0..<100 where Self.rowHeight(field) == height { try await Task.sleep(for: .milliseconds(20)) }
        #expect(try #require(Self.rowHeight(field)) > height + 40, "a line and a button")
        for kind in [.standard(.password), .standard(.userName), .custom(editor.draft.customFields[0].id)] as [EntryDraftFieldRef] {
            editor.putBack(kind)
        }
        #expect(texts() == before)
        for _ in 0..<100 where Self.rowHeight(field) != height { try await Task.sleep(for: .milliseconds(20)) }
        #expect(Self.rowHeight(field) == height && field.text == "\(name) 1234")
    }
    #endif

    @Test("Each field has its own notice, whose button acts on that field; a shown value that is typed is heard too", arguments: [
        #"\.onChange\(of: text\.wrappedValue\) \{\s*self\.reveal\.edited\(reveal, at: \.now\)\s*model\.typed\(in: reveal\.field\)\s*\}"#,
        #"typedOverNotice\(\.standard\(field\), name: Text\(label\)\)"#,
        #"typedOverNotice\(\.standard\(\.password\), name: Text\("Password"\)\)"#,
        #"typedOverNotice\(\.custom\(field\.id\), name: name\)"#,
        #"if model\.isTypedOver\(field\) \{ TypedOverNotice\(name: name\) \{ model\.putBack\(field\) \} \}"#
    ])
    func wiring(pattern: String) throws {
        let view = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Kadbix/Views/EntryEditorView.swift")
        #expect(try String(contentsOf: view, encoding: .utf8).matches(of: try Regex(pattern)).count == 1)
    }
}
