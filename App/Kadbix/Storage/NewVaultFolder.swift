// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// Where a new vault's file waits for the user to choose its place (LOT-043): a folder of its own in the app's temporary
/// folder, so that the file has the vault's name. It is already encrypted and verified; the system's dialog moves it away.
enum NewVaultFolder {
    static func write(
        _ file: NewVaultFile, named name: String, in root: URL = FileManager.default.temporaryDirectory
    ) throws(VaultStorageError) -> URL {
        let folder = root.appending(path: "NewVault-\(UUID().uuidString)", directoryHint: .isDirectory)
        let url = folder.appending(path: name, directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // The default protection, not "complete": it goes with the file, and its new place may need it while locked.
            try file.contents.write(to: url)
            return url
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw VaultStorageError(error)
        }
    }

    /// Removes the file's folder, and the file if it is still there.
    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    /// The file name for a vault's name: no character a file name cannot hold, not hidden, not too long for a storage
    /// service (255 bytes on APFS, extension included), and never empty.
    static func fileName(for vault: String) -> String {
        let refused = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)
        var name = vault.components(separatedBy: refused).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        if name.lowercased().hasSuffix(".kdbx") { name.removeLast(5) }
        while name.utf8.count > 200 { name.removeLast() }
        name = name.trimmingCharacters(in: .whitespaces)
        return (name.isEmpty ? "Vault" : name) + ".kdbx"
    }
}
