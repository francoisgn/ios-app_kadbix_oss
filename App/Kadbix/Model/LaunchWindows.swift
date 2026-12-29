// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// A window shown by itself over My Vaults when the app starts (#302, #303).
enum LaunchWindow: String, Identifiable {
    case whatsNew, languages

    var id: String { rawValue }
}

/// Which window comes next at launch: What's New once per version, then Languages once after a first install. Each is
/// recorded as it is shown, so neither comes back; Languages stays due when the app closes before it.
@MainActor
final class LaunchWindows {
    /// The last version whose launch was handled.
    static let seenVersionKey = "launch.seenVersion"
    /// A first install has not shown Languages yet.
    static let languagesDueKey = "launch.languagesDue"

    static let shared = LaunchWindows(
        version: AppVersionInfo.current.version,
        hasNotes: ReleaseNotes.all.contains { $0.version == AppVersionInfo.current.version },
        usedBefore: usedBefore(store: .app(), defaults: .standard),
        defaults: .standard)

    private let version: String
    private let hasNotes: Bool
    private let usedBefore: Bool
    private let defaults: UserDefaults
    /// The app window (iPad has several) that shows them, the first that asked.
    private var owner: UUID?

    init(version: String, hasNotes: Bool, usedBefore: Bool, defaults: UserDefaults) {
        self.version = version
        self.hasNotes = hasNotes
        self.usedBefore = usedBefore
        self.defaults = defaults
    }

    /// The next window for this app window, recorded as shown; nil when there is none left.
    /// `isHeld`: something more important is on screen, so nothing is shown nor recorded.
    func next(for window: UUID, isHeld: Bool = false) -> LaunchWindow? {
        guard !isHeld else { return nil }
        if owner == nil { owner = window }
        guard owner == window else { return nil }
        let seen = defaults.object(forKey: Self.seenVersionKey)
        if seen == nil && !usedBefore { defaults.set(true, forKey: Self.languagesDueKey) }
        if seen as? String != version {
            defaults.set(version, forKey: Self.seenVersionKey)
            if hasNotes { return .whatsNew }
        }
        guard defaults.bool(forKey: Self.languagesDueKey) else { return nil }
        defaults.removeObject(forKey: Self.languagesDueKey)
        return .languages
    }

    /// Whether a Kadbix that did not have these windows yet was used here: it kept a list of vaults or a choice.
    static func usedBefore(store: VaultLibraryStore, defaults: UserDefaults) -> Bool {
        FileManager.default.fileExists(atPath: store.file.path(percentEncoded: false))
            || [RevealMode.key, ClipboardLifetime.key, GeneratorModel.modeKey].contains { defaults.object(forKey: $0) != nil }
    }
}
