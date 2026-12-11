// SPDX-License-Identifier: MPL-2.0
import Foundation

/// How long a copied secret stays on the clipboard. Owner decisions (docs/DECISIONS.md `security.clipboard_lifetime`,
/// #103): 1 minute by default, adjustable in Settings, never endless (AGENTS.md §3.8: clipboard entries expire).
/// Stored as whole seconds; a missing, unknown or damaged value reads as the default (tolerant read: a value written
/// by a later version never breaks this one).
enum ClipboardLifetime: Int, CaseIterable, Identifiable, Sendable {
    case thirtySeconds = 30
    case oneMinute = 60
    case twoMinutes = 120
    case fiveMinutes = 300

    static let standard = ClipboardLifetime.oneMinute
    /// The `UserDefaults` key.
    static let key = "clipboard.lifetimeSeconds"

    var id: Int { rawValue }
    var seconds: TimeInterval { TimeInterval(rawValue) }

    /// The duration in words, in the user's language by default ("1 minute", « 30 secondes »).
    func text(locale: Locale = .autoupdatingCurrent) -> String {
        Duration.seconds(rawValue).formatted(.units(allowed: [.minutes, .seconds], width: .wide).locale(locale))
    }

    /// The stored choice, or the default.
    static func stored(in defaults: UserDefaults = .standard) -> ClipboardLifetime {
        // Only a stored whole number counts: `integer(forKey:)` would turn the string "120" into a choice, and
        // `intValue` would truncate 120.7 to one (review round 1).
        guard let number = defaults.object(forKey: key) as? NSNumber,
              let seconds = Int(exactly: number.doubleValue),
              let choice = ClipboardLifetime(rawValue: seconds) else { return standard }
        return choice
    }

    func store(in defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.key)
    }
}
