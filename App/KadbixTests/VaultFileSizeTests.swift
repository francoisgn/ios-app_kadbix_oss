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
        #expect(result.failureValue == .currentFileUnreadable(.tooLarge))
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

    @Test("A file that grows or is replaced after it was measured is never loaded above the limit")
    func changesAfterTheMeasure() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let grown = try sandbox.file("Grown.kdbx", bytes: 1_000)
        #expect(throws: VaultStorageError.tooLarge) {
            try VaultFileSnapshot(coordinated: grown, maximumBytes: 1_000) { try Self.append(3_000, to: grown) }
        }
        let growing = try sandbox.file("Growing.kdbx", bytes: 1_000)
        let whole = try VaultFileSnapshot(coordinated: growing, maximumBytes: 4_000) { try Self.append(3_000, to: growing) }
        #expect(whole.contents.count == 4_000, "within the limit: all of it, never a part")
        // Another file takes the name: what was measured is what is read.
        let replaced = try sandbox.file("Replaced.kdbx", bytes: 1_000)
        let snapshot = try VaultFileSnapshot(coordinated: replaced, maximumBytes: 1_000) {
            try Data(repeating: 9, count: 4_000).write(to: replaced, options: .atomic)
        }
        #expect(snapshot.contents == Data(repeating: 1, count: 1_000))
    }

    private static func append(_ count: Int, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(repeating: 2, count: count))
        try handle.close()
    }

    /// The app's own path, from the button to the message; only the limit is smaller.
    @Test("A save that would write a file above the limit: said, not suggested again, still stoppable; no write, no backup")
    @MainActor
    func saveAboveTheLimit() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try VaultOpenTests.vault(sandbox)
        let original = try Data(contentsOf: url)
        let backups = sandbox.folder.appending(path: "Backups")
        let (limits, controls) = (EventLog(), Controls())
        let unlock = UnlockModel(save: { request, control in
            limits.add("\(request.maximumFileBytes)")
            controls.keep(control)
            var small = request
            small.maximumFileBytes = 100
            return await VaultSaveQueue.run(small, control)
        }, backups: backups)
        let session = VaultSession(vaults: VaultsModelTests.patient(sandbox.store), unlock: unlock)
        session.picked(url)
        unlock.password = try DatabaseOpenerTests.password()
        await VaultSessionTests.unlockAndWait(session)
        var group = try unlock.group(#require(unlock.database?.root.uuid))
        group?.name = "Too much"
        try unlock.update(try #require(group))
        #expect(await session.save() == .failed(.replace(.tooLarge)))
        #expect(limits.events == ["\(512 << 20)"], "the app's own limit")
        #expect(unlock.saveFailure?.problem == .write(.replace(.tooLarge)))
        #expect(unlock.hasUnsavedChanges && unlock.nextSaveWouldFail)
        #expect(controls.last?.stop() == true, "it never started to replace the file")
        #expect(try Data(contentsOf: url) == original)
        let store = try VaultBackupFolder.store(for: try #require(session.row), in: backups)
        #expect(try store.list().isEmpty)
    }

    private final class Controls: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: SaveControl?
        var last: SaveControl? { lock.withLock { kept } }
        func keep(_ control: SaveControl) { lock.withLock { kept = control } }
    }
}
