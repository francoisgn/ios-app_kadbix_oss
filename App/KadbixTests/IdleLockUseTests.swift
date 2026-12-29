// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import SwiftUI
import Testing
#if os(iOS)
import UIKit
#endif
@testable import Kadbix

/// #331: what counts as using the app (`IdleLocking`), on a real window of the test host.
@MainActor
@Suite("Idle lock: what counts as using the app", .timeLimit(.minutes(1)))
struct IdleLockUseTests {
    #if os(iOS)
    /// A window of the test host's scene with the idle lock on it, its last touch 100 s old.
    @MainActor
    final class Host {
        let old = ContinuousClock.now.advanced(by: .seconds(-100))
        let idle: IdleLock
        let window: UIWindow
        let scene: UIWindowScene

        init(session: VaultSession) throws {
            scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            idle = IdleLock(now: old) {}
            window = UIWindow(windowScene: scene)
            let view = TextField("Field", text: .constant("")).modifier(IdleLocking(session: session, idle: idle))
            window.rootViewController = UIHostingController(rootView: view)
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
        }

        /// Whether the 5 minutes started again since the last time this was asked.
        func heard() -> Bool {
            defer { idle.restart(at: old) }
            return idle.lastActivity != old
        }

        func recognizers(_ window: UIWindow) -> [UIGestureRecognizer] {
            (window.gestureRecognizers ?? []).filter { $0 is ActivityRecognizer || $0 is WheelRecognizer }
        }

        isolated deinit { window.isHidden = true }
    }

    static func session() throws -> VaultSession { try VaultSessionTests.session(try VaultsModelTests.Sandbox()) }

    @Test("Each event of a window counts, and none is taken from the app; a window that comes later is heard too")
    func events() throws {
        let host = try Host(session: try Self.session())
        #expect(!host.heard(), "being shown is not being used")
        // The test host's own app watches the scene too: a set of recognizers for each watcher.
        let recognizers = host.recognizers(host.window)
        #expect(recognizers.contains { $0 is ActivityRecognizer } && recognizers.contains { $0 is WheelRecognizer })
        #expect(host.window.gestureRecognizers?.contains { $0 is UIHoverGestureRecognizer } == true)
        for recognizer in recognizers {
            #expect(!recognizer.shouldReceive(UIEvent()), "left to the app")
            #expect(!recognizer.cancelsTouchesInView && !recognizer.delaysTouchesBegan && !recognizer.delaysTouchesEnded)
        }
        // One kind at a time: the touches and keys, the wheel, the moves of the pointer.
        _ = host.heard()
        for recognizer in recognizers where recognizer is ActivityRecognizer { _ = recognizer.shouldReceive(UIEvent()) }
        #expect(host.heard(), "a touch or a key")
        for recognizer in recognizers where recognizer is WheelRecognizer { _ = recognizer.shouldReceive(UIEvent()) }
        #expect(host.heard(), "the wheel")
        for recognizer in recognizers { (recognizer as? ActivityRecognizer)?.watcher?.pointerMoved() }
        #expect(host.heard(), "the pointer")
        let later = UIWindow(windowScene: host.scene)
        defer { later.isHidden = true }
        later.isHidden = false
        #expect(!host.heard(), "a window that opens by itself is not a touch")
        for recognizer in host.recognizers(later) { _ = recognizer.shouldReceive(UIEvent()) }
        #expect(host.heard())
        let count = host.recognizers(later).count
        later.isHidden = true
        later.isHidden = false
        #expect(host.recognizers(later).count == count, "shown again: not twice")
    }

    @Test("Text that changes counts, for the system keyboard is outside the app: in this window's fields only")
    func typing() throws {
        let host = try Host(session: try Self.session())
        let (field, view, elsewhere) = (UITextField(), UITextView(), UITextField())
        host.window.addSubview(field)
        host.window.addSubview(view)
        _ = host.heard()
        NotificationCenter.default.post(name: UITextField.textDidChangeNotification, object: field)
        #expect(host.heard())
        NotificationCenter.default.post(name: UITextView.textDidChangeNotification, object: view)
        #expect(host.heard())
        NotificationCenter.default.post(name: UITextField.textDidChangeNotification, object: elsewhere)
        #expect(!host.heard(), "a field of no window here")
    }

    @Test("VoiceOver and Switch Control, whose gestures the app does not see: the element they move to counts, in this window")
    func assistive() throws {
        let host = try Host(session: try Self.session())
        let label = UILabel()
        host.window.addSubview(label)
        _ = host.heard()
        func focus(_ element: Any) {
            NotificationCenter.default.post(
                name: UIAccessibility.elementFocusedNotification, object: nil,
                userInfo: [UIAccessibility.focusedElementUserInfoKey: element])
        }
        focus(label)
        #expect(host.heard())
        focus(UIAccessibilityElement(accessibilityContainer: label))
        #expect(host.heard(), "an element that is no view")
        focus(NSObject())
        #expect(host.heard(), "an element whose window cannot be found: better a late lock than one under a VoiceOver user")
        focus(UILabel())
        #expect(!host.heard(), "of no window here")
    }

    @Test("A save that starts and ends by itself does not count")
    func saveIsNotUse() async throws {
        let setup = try await AutoLockSaveTests.Setup()
        let host = try Host(session: setup.session)
        _ = host.heard()
        setup.held.end(.success(SaveStateTests.landed))
        guard case .saved = await setup.session.save() else {
            Issue.record("not saved")
            return
        }
        host.window.layoutIfNeeded()
        #expect(!host.heard())
    }
    #endif

    @Test("The app's own idle lock locks the session")
    func locksTheSession() async throws {
        let fixture = try await PlacesModelTests.fixture()
        #expect(fixture.unlock.phase != .locked)
        IdleLocking.lock(fixture.session).activity(at: .now.advanced(by: .seconds(301)))
        #expect(fixture.unlock.phase == .locked)
    }

    @Test("The app's window has it; an opened vault, the file picker and the return to the app start the 5 minutes again")
    func wiring() throws {
        let app = EntryRevealTests.view.deletingLastPathComponent().deletingLastPathComponent()
        func count(_ pattern: String, in file: String) throws -> Int {
            try String(contentsOf: app.appending(path: file), encoding: .utf8).matches(of: try Regex(pattern)).count
        }
        #expect(try count(#"\.modifier\(IdleLocking\(session: session\)\)"#, in: "Views/RootView.swift") == 1)
        for pattern in [
            #"idle \?\? Self\.lock\(session\)"#,
            #"\.task \{ await idle\.run\(clock: ContinuousClock\(\)\) \}"#,
            #"\.onChange\(of: session\.unlock\.opens\) \{ idle\.restart\(\) \}"#,
            #"\.onChange\(of: session\.isPickingFile\) \{ idle\.activity\(\) \}"#,
            #"guard scenePhase == \.active, wasInBackground else \{ return \}\s*wasInBackground = false\s*idle\.activity\(\)"#
        ] {
            #expect(try count(pattern, in: "Views/IdleLocking.swift") == 1, "\(pattern)")
        }
    }
}
