// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI
import Testing
import UIKit
@testable import Kadbix

/// #318: the eye button of the unlock screen shows what was typed. The text appears under the field, which stays a
/// secure field: iOS never offers the password to autocorrection, dictation or another keyboard, and showing or
/// hiding touches neither the text, the cursor nor the keyboard. The state machine is tested in `RevealStateTests`.
@MainActor
@Suite("Unlock: show the typed password", .timeLimit(.minutes(1)))
struct UnlockRevealTests {
    static func model(_ result: Result<OpenedVault, DatabaseOpenError> = .failure(.wrongPassword)) -> UnlockModel {
        let model = UnlockModel { _, _ in result }
        model.choose(UnlockModelTests.file)
        return model
    }

    static func shown(_ model: UnlockModel) -> UnlockModel {
        model.reveal.toggle(.password, mode: .toggle, at: .now)
        return model
    }

    // MARK: When it hides

    @Test("Hidden by default; shown in the mode of the other hidden values, 30 s unless Settings says otherwise")
    func hiddenByDefault() throws {
        let model = Self.model()
        #expect(!model.reveal.isShown(.password))
        let now = ContinuousClock.now
        model.reveal.toggle(.password, defaults: try GeneratorModelTests.defaults(), at: now)
        #expect(model.reveal.isShown(.password))
        #expect(model.reveal.deadline == now.advanced(by: .seconds(30)))
    }

    @Test("An unlock hides it at once, and it stays hidden after a wrong password")
    func hiddenAfterFailure() async {
        let model = Self.shown(Self.model())
        model.password = "typed"
        model.unlock()
        #expect(model.phase == .opening)
        #expect(!model.reveal.isShown(.password))
        await model.openTask?.value
        #expect(model.phase == .failed(.wrongPassword))
        #expect(!model.reveal.isShown(.password))
    }

    @Test("Hidden once the vault opened, and after it locks again")
    func hiddenAfterOpening() async throws {
        let model = Self.shown(Self.model(.success(.inMemory(try UnlockModelTests.database()))))
        model.unlock()
        await model.openTask?.value
        #expect(model.opens == 1)
        #expect(!model.reveal.isShown(.password))
        model.lock()
        #expect(!model.reveal.isShown(.password))
    }

    @Test("Another vault chosen, or a lock, hides it: never shown for a password typed later")
    func hiddenForAnotherVault() {
        let model = Self.shown(Self.model())
        model.choose(URL(filePath: "/other.kdbx"))
        #expect(!model.reveal.isShown(.password))
        _ = Self.shown(model)
        model.lock()
        #expect(!model.reveal.isShown(.password))
    }

    @Test("Showing and hiding leave the typed text alone")
    func textKept() {
        let model = Self.model()
        model.password = "typed"
        for _ in 0..<3 {
            model.reveal.toggle(.password, mode: .toggle, at: .now)
            #expect(model.password == "typed")
        }
        model.reveal.sceneChanged(to: .inactive)
        #expect(!model.reveal.isShown(.password))
        #expect(model.password == "typed")
    }

    // MARK: The real field

    /// The unlock screen in a window of its own, and its text field.
    static func field(_ model: UnlockModel, in window: UIWindow) throws -> UITextField {
        window.rootViewController = UIHostingController(rootView: UnlockView(model: model, chooseKeyFile: {}))
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return try #require(find(in: window), "the unlock screen has a text field")
    }

    static func find(in view: UIView) -> UITextField? {
        (view as? UITextField) ?? view.subviews.lazy.compactMap(find(in:)).first
    }

    static func window() throws -> UIWindow {
        UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
    }

    @Test("The field stays a secure password field, shown or hidden: nothing for the keyboard to learn, AutoFill as before",
          arguments: [false, true])
    func fieldStaysSecure(isShown: Bool) throws {
        let model = isShown ? Self.shown(Self.model()) : Self.model()
        model.password = "abc"
        let window = try Self.window()
        defer { window.isHidden = true }
        let field = try Self.field(model, in: window)
        #expect(field.isSecureTextEntry)
        #expect(field.textContentType == .password)
        #expect(field.text == "abc")
    }

    @Test("Back in the field, a key adds to the text, and Delete removes one character: iOS clears a secure field there (#217)",
          arguments: [false, true])
    func returningToTheFieldKeepsText(isShown: Bool) throws {
        let model = isShown ? Self.shown(Self.model()) : Self.model()
        let window = try Self.window()
        defer { window.isHidden = true }
        let field = try Self.field(model, in: window)
        #expect(field.becomeFirstResponder())
        field.insertText("abc")
        #expect(model.password == "abc")
        field.resignFirstResponder()
        #expect(field.becomeFirstResponder())
        #expect(model.password == "abc", "coming back changes nothing by itself")
        field.insertText("d")
        #expect(model.password == "abcd")
        field.resignFirstResponder()
        #expect(field.becomeFirstResponder())
        field.deleteBackward()
        #expect(model.password == "abc")
    }

    @Test("Text put back when the focus returns is exactly what was typed: dashes, quotes, spaces, accents, another script",
          arguments: ["a--b \"c\" it's ", "e\u{301}té...", "كلمة سر ٣", "密码 🔑👩‍👩‍👧"])
    func returningKeepsExactText(typed: String) throws {
        let model = Self.model()
        model.password = typed
        let window = try Self.window()
        defer { window.isHidden = true }
        let field = try Self.field(model, in: window)
        #expect(field.becomeFirstResponder())
        field.insertText("x")
        #expect(Array(model.password.unicodeScalars) == Array((typed + "x").unicodeScalars))
    }

    @Test("Shown, the whole text is under the field, on as many lines as it needs, the largest text size included",
          arguments: [DynamicTypeSize.large, .accessibility5])
    func shownText(size: DynamicTypeSize) {
        func height(_ password: String, isShown: Bool) -> CGFloat {
            let model = isShown ? Self.shown(Self.model()) : Self.model()
            model.password = password
            let host = UIHostingController(rootView: UnlockPasswordField(model: model).dynamicTypeSize(size))
            return host.sizeThatFits(in: CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude)).height
        }
        let long = String(repeating: "Wm", count: 40)
        let hidden = height("abc", isShown: false)
        #expect(height(long, isShown: false) == hidden, "hidden: the length of the password does not show")
        #expect(height("", isShown: true) < height("abc", isShown: true), "nothing typed: no line")
        #expect(height("abc", isShown: true) > hidden)
        #expect(height(long, isShown: true) > height("abc", isShown: true), "wrapped, not cut")
        // As for a generated password: a line breaks only where it is full, and never with a hyphen that was not typed.
        let hyphens = String(repeating: "wwwwwwwww-", count: 8)
        #expect(height(hyphens, isShown: true) == height(String(repeating: "w", count: 80), isShown: true))
    }

    // MARK: Sources

    @Test("The eye is the shared button, and the shown text hides on time, in the background and with the screen")
    func wiring() throws {
        let url = EntryRevealTests.view.deletingLastPathComponent().appending(path: "UnlockView.swift")
        let text = try String(contentsOf: url, encoding: .utf8)
        for pattern in [
            #"RevealButton\(shown: isShown, name: Text\("Password"\)\) \{ model\.reveal\.toggle\(\.password\) \}"#,
            #"\.revealLifetime\(\$model\.reveal\)"#
        ] {
            #expect(text.matches(of: try Regex(pattern)).count == 1, "\(pattern)")
        }
    }
}
