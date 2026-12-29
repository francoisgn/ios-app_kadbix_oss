// SPDX-License-Identifier: MPL-2.0
import Foundation
import SwiftUI
import Testing
#if os(iOS)
import UIKit
#endif
@testable import Kadbix

/// The vault screen's side of docs/DECISIONS.md `ui.vault_back` (#253), on the app's own `VaultStack`:
/// the system's back button while everything is saved, the greyed one otherwise, and no way past it. The swipes themselves
/// were checked with real gestures (UI test, PR #275), not here.
@MainActor
@Suite("Back on the vault screen (ui.vault_back)", .timeLimit(.minutes(1)))
struct VaultBackScreenTests {
    #if os(iOS)
    /// The app's own stack (`VaultStack`), in a window of its own.
    @MainActor
    final class Screen {
        let window: UIWindow
        let host: UIHostingController<VaultStack>

        init(_ session: VaultSession) throws {
            let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
            window = UIWindow(windowScene: scene)
            host = UIHostingController(rootView: VaultStack(session: session))
            window.rootViewController = host
            window.isHidden = false
        }

        /// Takes down what is presented too: the search field's controller can keep the screen alive into the next test.
        func close() {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }

        var navigation: UINavigationController? { VaultBackScreenTests.navigation(host) }

        /// How many screens UIKit really shows: 1 is My Vaults alone.
        var depth: Int { navigation?.viewControllers.count ?? 0 }

        /// The vault screen is on top of the stack, with the system's back button hidden or not.
        func showsVault(hidingBack hidden: Bool) -> Bool {
            depth == 2 && navigation?.topViewController?.navigationItem.hidesBackButton == hidden
        }

        /// An alert is really presented over the stack.
        var showsAlert: Bool { host.presentedViewController is UIAlertController }

        /// The app's button in the place of the system's back button.
        var greyedBack: UIBarButtonItem? {
            navigation?.topViewController?.navigationItem.leadingItemGroups.flatMap(\.barButtonItems).first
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
        let screen = try Screen(fixture.session)
        defer { screen.close() }
        #expect(try await Self.reaches { screen.showsVault(hidingBack: false) }, "saved")
        try fixture.edit()
        #expect(try await Self.reaches { screen.showsVault(hidingBack: true) }, "unsaved")
        fixture.session.discardAndLock()
        #expect(try await Self.reaches { screen.showsVault(hidingBack: false) }, "locked")
    }

    @Test("Popped to My Vaults with unsaved changes, by anything: the vault is really on screen again, with the reason", arguments: [
        (fromEntry: false, animated: false), (fromEntry: false, animated: true), (fromEntry: true, animated: false),
        (fromEntry: true, animated: true)
    ])
    func refusedPopComesBack(fromEntry: Bool, animated: Bool) async throws {
        let fixture = try await VaultBackFixture()
        let session = fixture.session
        let screen = try Screen(session)
        defer { screen.close() }
        try fixture.edit()
        #expect(try await Self.reaches { screen.showsVault(hidingBack: true) }, "unsaved")
        if fromEntry {
            session.path.append(.entry(UUID()))
            #expect(try await Self.reaches { screen.depth == 3 }, "an entry is on screen")
        }
        // Twice: the stack that came back refuses like the first one.
        for round in 1...2 {
            screen.navigation?.popToRootViewController(animated: animated)
            #expect(try await Self.reaches { session.leaveRefused }, "the user is told, pop \(round)")
            #expect(
                try await Self.reaches { screen.showsVault(hidingBack: true) && screen.greyedBack != nil },
                "only the greyed back button, pop \(round): depth \(screen.depth), path \(session.path)")
            try fixture.expectKept("popped by UIKit")
            #expect(try await Self.reaches { screen.showsAlert }, "the alert is up, pop \(round)")
            // As its OK button does. UIKit ignores a pop under an alert, as it does a finger.
            session.leaveRefused = false
            #expect(try await Self.reaches { !screen.showsAlert }, "dismissed, pop \(round)")
        }
        // An animation that ends late changes nothing.
        try await Task.sleep(for: .seconds(1))
        #expect(screen.showsVault(hidingBack: true), "depth \(screen.depth)")
        #expect(session.path == [.vault] && session.unlock.hasUnsavedChanges, "still there")
        // Not stuck: Lock still asks and locks, back works again, and a row opens.
        session.discardAndLock()
        #expect(try await Self.reaches { screen.showsVault(hidingBack: false) }, "locked, on its unlock screen")
        screen.navigation?.popToRootViewController(animated: false)
        #expect(try await Self.reaches { screen.depth == 1 && session.path.isEmpty }, "back on My Vaults")
        await session.open(fixture.vaultB)
        #expect(try await Self.reaches { screen.depth == 2 }, "another row opens")
    }

    @Test("The greyed back button, as UIKit shows it: the back symbol in a faint tint, enabled, and a tap says why")
    func greyedBackButton() async throws {
        let fixture = try await VaultBackFixture()
        let screen = try Screen(fixture.session)
        defer { screen.close() }
        #expect(try await Self.reaches { screen.showsVault(hidingBack: false) }, "saved")
        #expect(screen.greyedBack == nil, "saved: the system's own button only")
        try fixture.edit()
        #expect(try await Self.reaches { screen.showsVault(hidingBack: true) && screen.greyedBack != nil }, "unsaved")
        let button = try #require(screen.greyedBack)
        #expect(button.image?.description.contains(KadbixSymbol.back.name) == true)
        // Seen on iOS 27.3: a foreground style leaves the symbol black, only the tint greys it.
        var alpha: CGFloat = 1
        let tint = try #require(button.tintColor).resolvedColor(with: screen.window.traitCollection)
        #expect(tint.getWhite(nil, alpha: &alpha) && alpha < 0.5, "greyed: \(tint)")
        #expect(button.isEnabled, "a disabled button could not say why")
        #expect(UIApplication.shared.sendAction(try #require(button.action), to: button.target, from: button, for: nil))
        #expect(try await Self.reaches { fixture.session.leaveRefused }, "a tap shows the alert")
        #expect(screen.depth == 2)
    }
    #endif

    @Test("VoiceOver reads why back is unavailable, and the edge swipe says it too")
    func backExplains() throws {
        // From the source: UIKit's bar button has no label unless an accessibility client runs, and SwiftUI keeps its
        // gesture recognizers out of the views' lists.
        let text = try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/RootView.swift"), encoding: .utf8)
        let label = #"\.accessibilityLabel\(Text\("Back, unavailable: changes not saved"\)\)"#
        #expect(try DesignSystemTests.count(label, in: text) == 1)
        let swipe = #"\.gesture\(BlockedBackSwipe\(isEnabled: session\.blocksLeaving, attempted: session\.refuseLeaving\)\)"#
        #expect(try DesignSystemTests.count(swipe, in: text) == 1)
    }
}
