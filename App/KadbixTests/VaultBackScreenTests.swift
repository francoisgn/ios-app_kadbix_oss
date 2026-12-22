// SPDX-License-Identifier: MPL-2.0
import Foundation
import SwiftUI
import Testing
#if os(iOS)
import UIKit
#endif
@testable import Kadbix

/// The vault screen's side of docs/DECISIONS.md `ui.vault_back` (#253), on the real `VaultScreen` in a navigation stack:
/// the system's back button while everything is saved, the greyed one otherwise. SwiftUI keeps its bridged recognizers out
/// of the views' lists, so the swipes themselves were checked with real gestures (UI test, PR #275), not here.
@MainActor
@Suite("Back on the vault screen (ui.vault_back)", .timeLimit(.minutes(1)))
struct VaultBackScreenTests {
    #if os(iOS)
    struct Host: View {
        @Bindable var session: VaultSession

        var body: some View {
            NavigationStack(path: $session.path) {
                Text(verbatim: "root").navigationDestination(for: VaultSession.Route.self) { _ in VaultScreen(session: session) }
            }
        }
    }

    static func navigation(_ controller: UIViewController) -> UINavigationController? {
        if let found = controller as? UINavigationController { return found }
        return controller.children.lazy.compactMap { navigation($0) }.first
    }

    /// Waits, at most 10 s, until the screen shows `condition`.
    static func reaches(_ condition: () -> Bool) async throws -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    @Test("The system's back button while saved, hidden (its swipes with it) while unsaved, back again once locked")
    func backFollowsUnsavedChanges() async throws {
        let fixture = try await VaultBackFixture()
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: Host(session: fixture.session))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        /// The vault screen is on top of the stack, with the system's back button hidden or not.
        func showsVault(hidingBack hidden: Bool) -> Bool {
            guard let navigation = Self.navigation(host), navigation.viewControllers.count == 2 else { return false }
            return navigation.topViewController?.navigationItem.hidesBackButton == hidden
        }
        #expect(try await Self.reaches { showsVault(hidingBack: false) }, "saved")
        try fixture.edit()
        #expect(try await Self.reaches { showsVault(hidingBack: true) }, "unsaved")
        fixture.session.discardAndLock()
        #expect(try await Self.reaches { showsVault(hidingBack: false) }, "locked")
    }
    #endif

    @Test("The greyed back button looks disabled, answers a tap, and VoiceOver reads why")
    func greyedBack() throws {
        let text = try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/RootView.swift"), encoding: .utf8)
        // On a toolbar button only the tint greys the symbol, and an accessibility value is dropped (seen on iOS 27.3).
        let button = #"Button\("Back", systemImage: KadbixSymbol\.back\.name, action: session\.refuseLeaving\)\s*"#
            + #"\.tint\(\.primary\.opacity\(0\.3\)\)\s*(?://[^\n]*\s*)*"#
            + #"\.accessibilityLabel\(Text\("Back, unavailable: changes not saved"\)\)"#
        #expect(try DesignSystemTests.count(button, in: text) == 1)
        let swipe = #"\.gesture\(BlockedBackSwipe\(isEnabled: session\.blocksLeaving, attempted: session\.refuseLeaving\)\)"#
        #expect(try DesignSystemTests.count(swipe, in: text) == 1, "the edge swipe says why too")
    }
}
