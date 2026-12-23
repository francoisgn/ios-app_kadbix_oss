// SPDX-License-Identifier: MPL-2.0
#if canImport(UIKit)
@testable import KDBXKit
import SwiftUI
import Testing
import UIKit
@testable import Kadbix

/// An alert that follows another one, on a real window: SwiftUI drops the second when it is asked for from the first one's button
/// (review of #298, #300 point 5).
@MainActor
@Suite("One alert after another", .timeLimit(.minutes(1)))
struct AlertOrderTests {
    @MainActor @Observable
    final class Editor {
        var notice: EditorNotice? = .inRecycleBin
    }

    struct Host: View {
        @Bindable var editor: Editor
        var body: some View {
            NavigationStack {
                Color.clear.editorChrome(
                    canSave: true, confirmsCancel: false, notice: $editor.notice, save: { false },
                    recovery: EditorRecovery(title: "Restore the Entry") {
                        editor.notice = .changedElsewhere
                        return false
                    }, close: {})
            }
        }
    }

    static func window(_ view: some View) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        return window
    }

    /// The alert up in the window that is not `other`; nil after ten seconds.
    static func alert(in window: UIWindow, after other: UIAlertController? = nil) async throws -> UIAlertController? {
        for _ in 0..<500 {
            var next = window.rootViewController?.presentedViewController
            while let shown = next {
                if let alert = shown as? UIAlertController, alert !== other, !alert.isBeingPresented { return alert }
                next = shown.presentedViewController
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        return nil
    }

    /// Taps the button: UIKit has no public call for it, so its handler is run as the alert goes away, as a tap does.
    static func tap(_ index: Int, of alert: UIAlertController) throws {
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        let action = alert.actions[index]
        let handler = try #require(action.value(forKey: "handler") as AnyObject?)
        alert.dismiss(animated: true)
        unsafeBitCast(handler, to: Handler.self)(action)
    }

    @Test("Restore the Entry ends in another notice: its alert shows, after the first one")
    func editor() async throws {
        let editor = Editor()
        let window = try Self.window(Host(editor: editor))
        defer { window.isHidden = true }
        let first = try #require(try await Self.alert(in: window))
        try Self.tap(0, of: first)
        let second = try await Self.alert(in: window, after: first)
        #expect(second != nil && editor.notice == .changedElsewhere)
    }

    @Test("Delete for Good refused, since a save started: the reason shows, after the question (#299)")
    func question() async throws {
        let fixture = try await PlacesModelTests.fixture()
        let window = try Self.window(Color.clear.modifier(PlacesPresentation(places: fixture.places)))
        defer { window.isHidden = true }
        fixture.places.startDelete(.object(.entry(fixture.known)))
        let first = try #require(try await Self.alert(in: window))
        fixture.unlock.isSaving = true
        defer { fixture.unlock.isSaving = false }
        try Self.tap(0, of: first)
        let second = try await Self.alert(in: window, after: first)
        #expect(second != nil && fixture.places.notice == .refused(.saving))
        #expect(second?.message == String(localized: PlaceMessage.reason(.saving)))
    }

    @Test("Asked for while another alert is up, the question and the message are not lost: they show once it has gone (iOS 26.5)",
          arguments: [true, false])
    func askedAgain(isQuestion: Bool) async throws {
        let fixture = try await PlacesModelTests.fixture()
        let window = try Self.window(Color.clear.modifier(PlacesPresentation(places: fixture.places)))
        defer { window.isHidden = true }
        let other = UIAlertController(title: "Other", message: nil, preferredStyle: .alert)
        window.rootViewController?.present(other, animated: false)
        #expect(try await Self.alert(in: window) === other)
        // Known is in the bin: asked. In A is not: done, and said.
        fixture.places.startDelete(.object(.entry(isQuestion ? fixture.known : fixture.inA)))
        try await Task.sleep(for: .seconds(1))
        other.dismiss(animated: true)
        let next = try await Self.alert(in: window, after: other)
        #expect(next?.message?.contains(isQuestion ? "Known" : "In A") == true)
        #expect((fixture.places.question != nil) == isQuestion && (fixture.places.notice != nil) == !isQuestion)
    }
}
#endif
