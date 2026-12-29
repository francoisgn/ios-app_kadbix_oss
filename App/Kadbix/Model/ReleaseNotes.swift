// SPDX-License-Identifier: MPL-2.0
import Foundation

/// What's New (#302), version by version. **To add a version**: put its notes first in `all`, and its strings in
/// `Localizable.xcstrings`. List only what is really in that version, in plain words. `ReleaseNotesTests` fails when
/// `MARKETING_VERSION` has no notes here.
struct ReleaseNotes: Sendable {
    struct Item: Sendable {
        let symbol: KadbixSymbol
        let title: LocalizedStringResource
        let text: LocalizedStringResource
    }

    let version: String
    let items: [Item]

    /// Newest first.
    static let all = [
        ReleaseNotes(version: "0.1.0", items: [
            Item(
                symbol: .openVault, title: "Your KeePass Vaults",
                text: "Open .kdbx files from iCloud Drive, this device or another storage service in the Files app."),
            Item(
                symbol: .keyFile, title: "Password, Key File, Face ID",
                text: "Unlock with a password, a key file or both, then with Face ID or Touch ID if you wish."),
            Item(
                symbol: .search, title: "Search a Vault",
                text: "Find an entry by its title, user name, URL, notes or tags. Passwords are never searched."),
            Item(
                symbol: .edit, title: "Edit and Save",
                text: "Change entries and groups, then save. Kadbix checks each save and keeps a backup of the previous version."),
            Item(
                symbol: .recycleBin, title: "Move, Delete, Restore",
                text: """
                    Move entries and groups, or delete them. What you delete goes to the recycle bin, where you can restore it, \
                    unless the bin of the vault is turned off.
                    """),
            Item(
                symbol: .importEntries, title: "Import Another KDBX File",
                text: "Bring its entries into the open vault. Kadbix reads each one again after the save, and does not change the file."),
            Item(
                symbol: .oneTimeCode, title: "One-Time Codes",
                text: "An entry shows its one-time code and the seconds left. Tap the code to copy it."),
            Item(
                symbol: .generator, title: "Password Generator",
                text: "Make passwords and passphrases, see how strong they are, or start from presets that follow published texts."),
            Item(
                symbol: .lock, title: "Go Back Without Locking",
                text: """
                    Go back to My Vaults and your vault stays unlocked. It locks when you tap Lock, open another vault, leave \
                    Kadbix for a while, or do not touch it for 5 minutes.
                    """),
            Item(
                symbol: .copy, title: "A Clipboard That Forgets",
                text: "A password you copy stays on this device, and leaves the clipboard after a while.")
        ])
    ]

    /// The notes of `version`, or the newest there are.
    static func shown(for version: String) -> ReleaseNotes {
        all.first { $0.version == version } ?? all[0]
    }
}
