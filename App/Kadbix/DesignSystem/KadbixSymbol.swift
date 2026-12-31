// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// Every SF Symbol the app shows, in one place (docs/DESIGN.md): screens never spell a symbol name, so a concept keeps
/// one symbol everywhere and a test checks each one exists on the platform.
enum KadbixSymbol: CaseIterable, Sendable {
    /// The action that picks a vault in Files.
    case openVault
    /// The action that locks the open vault.
    case lock
    /// The vault is unlocked (its row in My Vaults, #253).
    case unlocked
    /// Back, greyed while the vault has unsaved changes (#253): the system's own back symbol.
    case back
    /// A group of entries.
    case group
    /// An entry.
    case entry
    /// A vault with no group and no entry.
    case emptyVault
    /// An error the user must read; also a vault that cannot be reached.
    case warning
    /// Pin a vault to the top of My Vaults, and the pinned badge.
    case pin
    /// Unpin a vault.
    case unpin
    /// Hide a vault from My Vaults (kept, not shown).
    case hide
    /// Show a hidden vault again; "show hidden vaults".
    case show
    /// Remove a vault from the list (the file is untouched).
    case remove
    /// Check whether a vault can be reached.
    case check
    /// Sort menu.
    case sort
    /// The vault was checked and can be opened.
    case available
    /// The vault is in iCloud, not downloaded.
    case inCloud
    /// Stored in iCloud Drive.
    case storageCloud
    /// Stored on the device or with another provider.
    case storageLocal
    /// Find a vault that moved ("Locate…").
    case locate
    /// One-time codes.
    case oneTimeCode
    /// The password generator.
    case generator
    /// Make a new generated value.
    case regenerate
    /// Copy a value (to the local, expiring pasteboard).
    case copy
    /// The value was copied.
    case copied
    /// Close a sheet (a cross).
    case close
    /// Open an entry's URL in the browser.
    case openURL
    /// Put the generated value into the entry being edited.
    case useValue
    /// A key file (choose one to unlock a vault).
    case keyFile
    /// Biometric unlock, one symbol per biometry.
    case faceID, touchID, opticID
    /// The vault's recycle bin (deleted entries and groups, KDBX `Meta.RecycleBinUUID`).
    case recycleBin
    /// Add something: a new entry, a custom field (LOT-040).
    case add
    /// Bring the entries of another file into the open vault (#252).
    case importEntries
    /// The open vault and its file were merged (#41).
    case merge
    /// A setting of the vault, in a merge (#41).
    case vaultSetting
    /// The chosen one of a few choices (#252).
    case chosen
    /// Edit a group (LOT-040).
    case edit
    /// Take an entry or a group out of the recycle bin (#213).
    case restore
    /// Move an entry or a group to another group (#213).
    case move
    /// Delete an entry or a group, empty the recycle bin (#299).
    case delete
    /// The open vault has edits that are not saved to its file (LOT-040).
    case unsaved
    /// The app's settings (#198).
    case settings
    /// Write to the developer (#304).
    case mail
    /// The generator preset the user tapped, while the options are still its own (#136): a radio button's dot, not the
    /// check mark of a copied value or an available vault.
    case chosenPreset

    /// The storage icon of a vault: iCloud when the system reports the file in iCloud storage (`isUbiquitousItemKey`).
    static func storage(isCloud: Bool) -> KadbixSymbol {
        isCloud ? .storageCloud : .storageLocal
    }

    /// The generator's primary action: copy (a check mark once copied), or use the value in the entry editor.
    static func generatorAction(copies: Bool, done: Bool) -> KadbixSymbol {
        guard copies else { return .useValue }
        return done ? .copied : .copy
    }

    /// The action on a hidden value: show it, or hide it again once shown.
    static func revealAction(isShown: Bool) -> KadbixSymbol {
        isShown ? .hide : .show
    }

    /// How an import ended: every entry in the vault and checked, or something to read.
    static func importEnding(isComplete: Bool) -> KadbixSymbol {
        isComplete ? .available : .warning
    }

    /// What a merge is about.
    static func merged(_ kind: MergeListing.ItemKind) -> KadbixSymbol {
        switch kind {
        case .entry: .entry
        case .group: .group
        case .setting: .vaultSetting
        }
    }

    /// The symbol of a biometry.
    static func biometry(_ kind: BiometryKind) -> KadbixSymbol {
        switch kind {
        case .faceID: .faceID
        case .touchID: .touchID
        case .opticID: .opticID
        }
    }

    /// The symbol as a view, where the concept is data (a note of What's New).
    var image: Image { Image(systemName: name) }

    /// The SF Symbols name.
    var name: String {
        switch self {
        case .openVault: "folder"
        case .lock: "lock"
        case .unlocked: "lock.open"
        case .back: "chevron.backward"
        case .group: "folder"
        case .entry: "key"
        case .emptyVault: "tray"
        case .warning: "exclamationmark.triangle"
        case .pin: "pin"
        case .unpin: "pin.slash"
        case .hide: "eye.slash"
        case .show: "eye"
        case .remove: "trash"
        case .check: "arrow.clockwise"
        case .sort: "arrow.up.arrow.down"
        case .available: "checkmark.circle.fill"
        case .inCloud: "icloud.and.arrow.down"
        case .storageCloud: "icloud"
        case .storageLocal: "internaldrive"
        case .locate: "magnifyingglass"
        case .oneTimeCode: "timer"
        case .generator: "dice"
        case .regenerate: "arrow.triangle.2.circlepath"
        case .copy: "doc.on.doc"
        case .copied: "checkmark"
        case .close: "xmark"
        case .openURL: "safari"
        case .useValue: "checkmark.circle"
        case .keyFile: "lock.doc"
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        case .recycleBin: "xmark.bin"
        case .add: "plus"
        case .importEntries: "square.and.arrow.down"
        case .merge: "arrow.triangle.merge"
        case .vaultSetting: "slider.horizontal.3"
        case .chosen: "checkmark"
        case .edit: "pencil"
        case .restore: "arrow.uturn.backward"
        case .move: "folder"
        case .delete: "trash"
        case .unsaved: "square.and.pencil"
        case .settings: "gearshape"
        case .mail: "envelope"
        case .chosenPreset: "circle.inset.filled"
        }
    }
}
