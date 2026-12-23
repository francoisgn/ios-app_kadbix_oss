// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// LOT-041 part 2 (#40): where the backups of a vault are kept.
@Suite("Vault backup folder")
struct VaultBackupFolderTests {
    @Test("One folder per vault, protected files, excluded from the device's backups, again after it was recreated")
    func folder() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let root = sandbox.folder.appending(path: "Backups")
        let (first, second) = (UUID(), UUID())
        let store = try VaultBackupFolder.store(for: first, in: root)
        let other = try VaultBackupFolder.store(for: second, in: root)
        #expect(store.directory != other.directory)
        #expect(store.writingOptions == [.atomic, .completeFileProtection])
        let backup = try store.add(Data("previous".utf8), created: .now)
        #expect(try VaultBackupFolder.store(for: first, in: root).contents(of: backup) == Data("previous".utf8))
        #expect(try other.list().isEmpty)
        #expect(try excluded(store.directory))
        #expect(try excluded(other.directory))
        try FileManager.default.removeItem(at: root)
        #expect(try excluded(VaultBackupFolder.store(for: first, in: root).directory))
    }

    @Test("In Application Support, the app's private container")
    func place() {
        #expect(VaultBackupFolder.root == URL.applicationSupportDirectory.appending(path: "Kadbix/Backups"))
    }

    @Test("A folder that cannot be made is an error, not an unprotected backup somewhere else")
    func refused() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let file = try sandbox.file("in-the-way")
        #expect(throws: VaultStorageError.self) { try VaultBackupFolder.store(for: UUID(), in: file) }
    }

    private func excluded(_ url: URL) throws -> Bool {
        var url = url
        url.removeAllCachedResourceValues()
        return try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup ?? false
    }
}
