// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// Where the backups of a vault live: one folder per row of My Vaults in the app's private container, for the engine's
/// `DirectoryBackupStore` (docs/DECISIONS.md `storage.backups_in_engine`). The files are unreadable while the device is
/// locked and stay out of the device's own backups (owner note on #40; the opt-in is a later part).
enum VaultBackupFolder {
    static var root: URL { URL.applicationSupportDirectory.appending(path: "Kadbix/Backups") }

    /// The store of a vault's backups, its folder made and excluded. Call it before each save: the exclusion is set
    /// again, in case the folder was made anew. A folder that cannot be made or excluded is an error: no backup is
    /// written where it would leave the device.
    static func store(for vault: VaultRecord.ID, in root: URL = root) throws(VaultStorageError) -> DirectoryBackupStore {
        var folder = root.appending(path: vault.uuidString, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
        } catch {
            throw VaultStorageError(error)
        }
        return DirectoryBackupStore(directory: folder, writingOptions: [.atomic, .completeFileProtection])
    }
}
