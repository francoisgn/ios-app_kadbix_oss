// SPDX-License-Identifier: MPL-2.0
import Foundation
#if os(iOS)
import UIKit
import UniformTypeIdentifiers
#endif

/// Copies a secret so that it stays on this device and leaves the pasteboard on its own (AGENTS.md §3.8). Sources:
/// `UIPasteboard.setItems(_:options:)`; `UIPasteboard.OptionsKey.localOnly`: "the pasteboard items should not be
/// available to other devices through the Handoff feature"; `.expirationDate`: "The time and date that you want the
/// system to remove the pasteboard items from the pasteboard" (UIKit, iOS 10+, read 2026-12-06).
enum SecurePasteboard {
    /// How long a copied secret stays: the user's choice (#103), 1 minute by default.
    static func lifetime(defaults: UserDefaults = .standard) -> TimeInterval {
        ClipboardLifetime.stored(in: defaults).seconds
    }

    /// The stored lifetime in words, in the user's language by default ("1 minute", « 30 secondes »). Read once per
    /// call: a view showing it does not refresh when the choice changes (Settings, part 2, needs an observable source).
    static func lifetimeText(defaults: UserDefaults = .standard, locale: Locale = .autoupdatingCurrent) -> String {
        ClipboardLifetime.stored(in: defaults).text(locale: locale)
    }

    /// Copies `value`; false where the platform has no expiring pasteboard yet (macOS, ADR 0008 M7).
    @MainActor
    @discardableResult
    static func copy(_ value: String, now: Date = .now, defaults: UserDefaults = .standard) -> Bool {
        #if os(iOS)
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: value]], options: options(now: now, defaults: defaults))
        return true
        #else
        return false
        #endif
    }

    #if os(iOS)
    /// Local-only (no Handoff), removed by the system after the chosen lifetime.
    static func options(now: Date, defaults: UserDefaults = .standard) -> [UIPasteboard.OptionsKey: Any] {
        [.localOnly: true, .expirationDate: now.addingTimeInterval(lifetime(defaults: defaults))]
    }
    #endif
}
