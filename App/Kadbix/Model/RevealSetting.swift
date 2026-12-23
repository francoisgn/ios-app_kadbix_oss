// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import SwiftUI

/// The eye button's mode as a stored choice (#167, docs/DECISIONS.md `entry.reveal_default`): temporary (30 s) unless
/// the user picks the toggle in Settings. The engine reads the value tolerantly (`RevealMode.init(stored:)`): missing,
/// unknown or damaged reads as temporary. The Settings row comes with the Settings screen (#87, #199).
extension RevealMode {
    /// The `UserDefaults` key.
    static let key = "entry.revealMode"

    /// The stored choice, or the default.
    static func stored(in defaults: UserDefaults = .standard) -> RevealMode {
        RevealMode(stored: defaults.object(forKey: key))
    }

    func store(in defaults: UserDefaults = .standard) {
        defaults.set(storedValue, forKey: Self.key)
    }
}

extension RevealState {
    /// The eye button, in the mode the user chose; the mode is read at each tap, so a change in Settings applies to the
    /// next reveal.
    mutating func toggle(_ key: Key, defaults: UserDefaults = .standard, at now: Instant = .now) {
        toggle(key, mode: RevealMode.stored(in: defaults), at: now)
    }

    /// Shown values never outlive the foreground: hidden at once, timer included, as soon as the scene is not active
    /// (app switcher, Control Center, background). Source: Apple, `ScenePhase.inactive`: "The scene is in the
    /// foreground but should pause its work" (SwiftUI, read 2026-12-07, as in `AutoLock`).
    mutating func sceneChanged(to phase: ScenePhase) {
        if phase != .active { hideAll() }
    }
}
