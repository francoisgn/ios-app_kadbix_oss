// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// #282: a vault file above 512 MiB is neither loaded nor written, at open and in the save (docs/DECISIONS.md
/// storage.vault_size). Real files; those above the limit hold no data on disk. Only the tests that open a vault run on
/// the main actor: `SaveExclusion` refuses it.
@Suite("Vault file size", .timeLimit(.minutes(2)))
struct VaultFileSizeTests {
    /// The file grows with no data on disk; loading it would cost 512 MiB.
    @Test("A KDBX file above the limit is refused with the « too large » message, before it is loaded")
    @MainActor
    func refusedAboveTheLimit() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try VaultOpenTests.vault(sandbox)
        try Self.growAboveTheLimit(url)
        let result = await UnlockModel.openFile(url, credentials: .init(password: try DatabaseOpenerTests.password()))
        #expect(throws: DatabaseOpenError.tooLarge) { try result.get() }
    }

    /// One byte above the largest file the app loads, 512 MiB (owner decision on #282).
    static func growAboveTheLimit(_ url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: (512 << 20) + 1)
        try handle.close()
    }

    @Test("A save over a file that has grown above the limit does not load it and writes nothing")
    @MainActor
    func fileAboveTheLimit() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try VaultOpenTests.vault(sandbox)
        let backups = sandbox.folder.appending(path: "Backups")
        let vault = UUID()
        let model = try await VaultOpenTests.opened(url)
        try Self.growAboveTheLimit(url)
        let before = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
        let result = try await VaultSaveTests.save(model, at: url, backups: backups, vault: vault)
        #expect(result.failureValue == .currentFileUnreadable(.failed("too large")))
        let after = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
        #expect(after[.systemFileNumber] as? Int == before[.systemFileNumber] as? Int, "the same file, not replaced")
        #expect(after[.modificationDate] as? Date == before[.modificationDate] as? Date)
        #expect(after[.size] as? Int == (512 << 20) + 1)
        #expect(try VaultBackupFolder.store(for: vault, in: backups).list().isEmpty)
    }

    @Test("A file at the limit is read, one byte above it is not; a link is measured by its target")
    func readAtTheLimit() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx", bytes: 1_000)
        #expect(try VaultFileSnapshot(coordinated: url, maximumBytes: 1_000).contents.count == 1_000)
        #expect(throws: VaultStorageError.tooLarge) { try VaultFileSnapshot(coordinated: url, maximumBytes: 999) }
        let link = sandbox.folder.appending(path: "Link.kdbx")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        #expect(throws: VaultStorageError.tooLarge) { try VaultFileSnapshot(coordinated: link, maximumBytes: 999) }
        #expect(DatabaseOpener.maximumFileBytes == 512 << 20)
    }

    @Test("Bytes above the limit are not written: the app could neither read them back nor open them again")
    func replaceAboveTheLimit() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx", bytes: 100_000)
        let file = CoordinatedVaultFile(url: url, presenter: nil, exclusion: SaveExclusion())
        #expect(throws: VaultWriteError.replace(.failed("too large"))) {
            try file.withExclusiveAccess { () throws(VaultWriteError) in
                // Zeroes the system hands out as they are touched: nothing touches them when the write is refused.
                do throws(VaultStorageError) { try file.replace(with: Data(count: (512 << 20) + 1)) } catch { throw .replace(error) }
            }
        }
        #expect(try FileHandle(forReadingFrom: url).seekToEnd() == 100_000)
    }
}
