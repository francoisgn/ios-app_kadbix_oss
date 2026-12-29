// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import SwiftUI
import Testing
import UIKit
@testable import Kadbix

/// #254, #286: the alert of a failure, in a window: it is really on screen, says the right vault, and stays until it was read
/// (review rounds 1 and 2 of #287).
@MainActor
@Suite("Failure alert", .timeLimit(.minutes(3)), .serialized)
struct SaveFailureAlertTests {
    typealias Setup = AutoLockSaveTests.Setup

    /// The alert on screen, in a window of the test.
    static func alert(in window: UIWindow, titled part: String?) async -> UIAlertController? {
        for _ in 0..<500 {
            var top = window.rootViewController
            while let next = top?.presentedViewController { top = next }
            let alert = top as? UIAlertController
            if part == nil, alert == nil { return nil }
            if let part, let alert, part.isEmpty || alert.title?.contains(part) == true,
               !alert.isBeingDismissed, !alert.isBeingPresented { return alert }
            try? await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("the alert did not become \(part ?? "nothing")")
        return nil
    }

    @Test("The alert keeps the failure it shows when another one comes, and shows that one once the first was read")
    func alertKeepsItsFailure() async throws {
        let setup = try await Setup()
        let family = try await UnreadFailureTests.familyFailedWorkOpen(setup)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Color.clear.modifier(SaveFailureAlert(model: setup.unlock)))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let first = await Self.alert(in: window, titled: "Family")
        setup.held.end(.failure(.replace(.notPermitted)))
        setup.session.deviceLocked()
        _ = await setup.session.lockSave?.value
        try await Task.sleep(for: .milliseconds(500))
        #expect(await Self.alert(in: window, titled: "Family") === first)
        let unread = try #require(setup.unlock.unread)
        #expect(unread.failure.row == family)
        setup.unlock.saveFailureRead(unread.id)
        let read = ContinuousClock.now
        #expect(await Self.alert(in: window, titled: "Work") != nil)
        #expect(read.duration(to: .now) >= SaveFailureAlert.pause, "asked for earlier, SwiftUI drops it now and then")
        setup.unlock.saveFailureRead(try #require(setup.unlock.unread).id)
        #expect(await Self.alert(in: window, titled: nil) == nil)
    }

    @Test("An alert in a window that is hidden is not on screen: it holds no other alert back")
    func hiddenWindow() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        let before = AlertsOnScreen.now()
        window.rootViewController?.present(UIAlertController(title: "Left", message: nil, preferredStyle: .alert), animated: false)
        #expect(await Self.alert(in: window, titled: "Left") != nil)
        #expect(before.hasNewOne)
        window.isHidden = true
        #expect(window.rootViewController?.presentedViewController != nil, "still up in its window")
        #expect(!before.hasNewOne)
        window.rootViewController?.dismiss(animated: false)
    }

    /// A screen that already shows something else: an editor's sheet.
    struct Busy: View {
        let model: UnlockModel
        @State var showsSheet = true
        let close: AsyncStream<Void>

        var body: some View {
            Color.clear
                .sheet(isPresented: $showsSheet) { Color.clear }
                .modifier(SaveFailureAlert(model: model))
                .task {
                    for await _ in close { showsSheet = false }
                }
        }
    }

    @Test("Something else is on screen when the failure comes, an editor's sheet: said over it, or as soon as it closes")
    func alertAfterASheet() async throws {
        let setup = try await Setup()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let (close, closing) = AsyncStream<Void>.makeStream()
        window.rootViewController = UIHostingController(rootView: Busy(model: setup.unlock, close: close))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for _ in 0..<500 where window.rootViewController?.presentedViewController == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(window.rootViewController?.presentedViewController != nil, "the sheet")
        setup.held.end(.failure(.replace(.noSpace)))
        await setup.session.save()
        try await Task.sleep(for: .seconds(2))
        closing.yield()
        #expect(await Self.alert(in: window, titled: setup.unlock.title) != nil)
        setup.unlock.saveFailureShown()
        #expect(await Self.alert(in: window, titled: nil) == nil)
    }

    @Test("OK reads the failure that the alert shows, by its own identifier (source scan)")
    func okReadsWhatIsShown() throws {
        let text = try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/SaveMessage.swift"), encoding: .utf8)
        #expect(text.contains("Button(\"OK\", role: .cancel) { model.saveFailureRead(unread.id) }"))
    }

    /// Names a file can have, and that Markdown, a format or a comparison could change.
    nonisolated static let names = [
        "*Family*", "_my_ vault", "a [b](c) d", "50% ~~x~~ `y`", "%@ %d %%", "\\*x\\* \\(y)", "https://example.com", "e\u{301}te\u{301}",
        "two\nlines", " space ", "“quoted”", "\u{202E}rtl"
    ]

    @Test("Whatever the vault's name, the alert shows it as it is, and stays until it is read", arguments: names)
    func anyName(name: String) async throws {
        let setup = try await Setup()
        setup.unlock.lock()
        setup.unlock.tell(.init(row: UUID(), date: nil, ending: .timeUp), of: name)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Color.clear.modifier(SaveFailureAlert(model: setup.unlock)))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let first = try #require(await Self.alert(in: window, titled: ""))
        #expect(first.title?.contains(name) == true, "\(first.title ?? "")")
        // Twice the time after which one that is not on screen is asked for again.
        for _ in 0..<25 {
            try await Task.sleep(for: .milliseconds(100))
            #expect(window.rootViewController?.presentedViewController === first)
        }
        setup.unlock.saveFailureShown()
        #expect(await Self.alert(in: window, titled: nil) == nil)
    }

    /// An editor's sheet is up, so our alert is refused, and another alert is on screen, in another window: `first`, before ours
    /// was asked for and for good; or just after, and gone later.
    @Test("Another alert is up while ours is refused: it is not taken for ours", arguments: [true, false])
    func besideAnotherAlert(first: Bool) async throws {
        let setup = try await Setup()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let (window, other) = (UIWindow(windowScene: scene), UIWindow(windowScene: scene))
        let (close, closing) = AsyncStream<Void>.makeStream()
        other.rootViewController = UIViewController()
        other.makeKeyAndVisible()
        window.rootViewController = UIHostingController(rootView: Busy(model: setup.unlock, close: close))
        window.makeKeyAndVisible()
        defer { (window.isHidden, other.isHidden) = (true, true) }
        for _ in 0..<500 where window.rootViewController?.presentedViewController == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        // While the sheet still comes up: SwiftUI drops an alert asked for then, and keeps one asked for later.
        let rival = UIAlertController(title: "Rival", message: nil, preferredStyle: .alert)
        if first { other.rootViewController?.present(rival, animated: false) }
        setup.held.end(.failure(.replace(.noSpace)))
        await setup.session.save()
        if !first {
            // Once ours was asked for, before it is looked for.
            try await Task.sleep(for: .milliseconds(200))
            other.rootViewController?.present(rival, animated: false)
        }
        try await Task.sleep(for: .seconds(3))
        #expect(rival.presentingViewController != nil)
        if !first { rival.dismiss(animated: false) }
        closing.yield()
        #expect(await Self.alert(in: window, titled: setup.unlock.title) != nil)
        setup.unlock.saveFailureShown()
    }
}
