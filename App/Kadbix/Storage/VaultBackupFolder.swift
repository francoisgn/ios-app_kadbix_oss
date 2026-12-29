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
        var folder = folder(of: vault, in: root)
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

    /// How many backups of a vault there are.
    static func count(for vault: VaultRecord.ID, in root: URL) throws -> Int {
        try DirectoryBackupStore(directory: folder(of: vault, in: root)).list().count
    }

    /// Does what a chore says; nothing when the folder is not there. A move that stops half-way is finished by the next try.
    static func run(_ chore: BackupChore, in root: URL) throws {
        let files = FileManager.default
        let folder = folder(of: chore.from, in: root)
        guard files.fileExists(atPath: folder.path(percentEncoded: false)) else { return }
        if let vault = chore.into {
            let kept = try store(for: vault, in: root).directory
            for name in try files.contentsOfDirectory(atPath: folder.path(percentEncoded: false)) {
                try files.moveItem(at: folder.appending(path: name), to: kept.appending(path: name))
            }
        }
        try files.removeItem(at: folder)
    }

    private static func folder(of vault: VaultRecord.ID, in root: URL) -> URL {
        root.appending(path: vault.uuidString, directoryHint: .isDirectory)
    }
}
