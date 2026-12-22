// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// LOT-041 part 2 (#40): the app's vault file. One coordinated write around the whole protocol, balanced access, an
/// atomic replace, errors as the engine names them.
@Suite("Coordinated vault file", .timeLimit(.minutes(2)))
struct CoordinatedVaultFileTests {
    private let old = Data(repeating: 1, count: 100_000)
    private let new = Data(repeating: 2, count: 90_000)

    @Test("Inside the access: the file reads, is replaced, and reads back with its new date")
    func readReplaceRead() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx", bytes: 100_000)
        let past = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: url.path(percentEncoded: false))
        let file = CoordinatedVaultFile(url: url, presenter: nil)
        let (before, after) = try file.withExclusiveAccess { () throws(VaultWriteError) in
            do throws(VaultStorageError) {
                let before = try file.read()
                try file.replace(with: new)
                return (before, try file.read())
            } catch { throw .replace(error) }
        }
        #expect(before.contents == old)
        #expect(before.modificationDate == past)
        #expect(after.contents == new)
        // URL caches its resource values: the second read must not answer with the date of the first.
        #expect(try #require(after.modificationDate) > past)
        #expect(try Data(contentsOf: url) == new)
    }

    @Test("The replace is atomic: a program that had the old file open still reads all of it")
    func atomic() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx", bytes: 100_000)
        let opened = try FileHandle(forReadingFrom: url)
        let file = CoordinatedVaultFile(url: url, presenter: nil)
        try file.withExclusiveAccess { () throws(VaultWriteError) in
            do throws(VaultStorageError) { try file.replace(with: new) } catch { throw .replace(error) }
        }
        #expect(try opened.readToEnd() == old)
        #expect(try Data(contentsOf: url) == new)
    }

    @Test("Another coordinated reader waits until the access ends: it never sees the file between two steps")
    func othersWait() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx")
        let log = EventLog()
        let file = CoordinatedVaultFile(url: url, presenter: nil)
        file.withExclusiveAccessForTest {
            DispatchQueue.global().async {
                var error: NSError?
                NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &error) { _ in
                    log.add("other read")
                }
            }
            Thread.sleep(forTimeInterval: StorageTests.pause)
            log.add("access ends")
        }
        #expect(await log.wait(for: "other read"))
        #expect(log.events == ["access ends", "other read"])
    }

    @Test("The access waits for a write already under way, then sees its bytes")
    func waitsForOthers() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx")
        let other = try await OtherWriter(holding: url, thenWriting: new)
        let log = EventLog()
        let new = new
        DispatchQueue.global().async {
            let file = CoordinatedVaultFile(url: url, presenter: nil)
            file.withExclusiveAccessForTest { log.add((try? file.read().contents) == new ? "new bytes" : "old bytes") }
        }
        try await Task.sleep(for: .seconds(StorageTests.pause))
        #expect(log.events.isEmpty)
        #expect(await other.finish())
        #expect(await log.wait(for: "new bytes"))
    }

    @Test("Another program with the file open is asked to save its changes, and never told that the file is being deleted")
    func othersSaveFirst() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx")
        let editing = EditingPresenter(url, changes: new)
        defer { editing.remove() }
        let file = CoordinatedVaultFile(url: url, presenter: nil)
        let read = EventLog()
        let new = new
        file.withExclusiveAccessForTest { read.add((try? file.read().contents) == new ? "their changes" : "the old bytes") }
        #expect(editing.log.events == ["asked to save"])
        #expect(read.events == ["their changes"])
    }

    @Test("A file renamed while the access waits: the read and the replace follow it, nothing is left under the old name")
    func followsRename() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx", bytes: 100_000)
        let renamed = sandbox.folder.appending(path: "Renamed.kdbx")
        let mover = try await OtherMover(holding: url, thenMovingTo: renamed)
        let log = EventLog()
        let (old, new) = (old, new)
        DispatchQueue.global().async {
            let file = CoordinatedVaultFile(url: url, presenter: nil)
            file.withExclusiveAccessForTest {
                log.add((try? file.read().contents) == old ? "read" : "not read")
                try? file.replace(with: new)
            }
            log.add("ended")
        }
        try await Task.sleep(for: .seconds(StorageTests.pause))
        #expect(log.events.isEmpty)
        #expect(await mover.finish())
        #expect(await log.wait(for: "ended"))
        #expect(log.events == ["read", "ended"])
        #expect(try Data(contentsOf: renamed) == new)
        #expect(!FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
    }

    @Test("Every start of the security scope has its stop: success, failure inside, coordination refused; none when not granted")
    func balancedScope() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx")
        let counter = ScopeCounter()
        let file = CoordinatedVaultFile(url: url, presenter: nil, scope: counter.scope())
        file.withExclusiveAccessForTest {}
        #expect(counter.started == [url])
        #expect(counter.stopped == [url])
        #expect(throws: VaultWriteError.backupNotVerified) {
            try file.withExclusiveAccess { () throws(VaultWriteError) in throw .backupNotVerified }
        }
        let refusing = RefusingPresenter(url, error: RefusingPresenter.unreachable)
        defer { refusing.remove() }
        #expect(throws: VaultWriteError.self) { try file.withExclusiveAccess { () throws(VaultWriteError) in } }
        #expect(counter.started.count == 3)
        #expect(counter.stopped.count == 3)
        let refused = ScopeCounter()
        let container = try sandbox.file("B.kdbx")
        CoordinatedVaultFile(url: container, presenter: nil, scope: refused.scope(grants: false)).withExclusiveAccessForTest {}
        #expect(refused.started == [container])
        #expect(refused.stopped.isEmpty)
    }

    @Test("A refused coordination is an access error, named by its cause; nothing runs")
    func coordinationRefused() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx")
        let refusing = RefusingPresenter(url, error: RefusingPresenter.unreachable)
        defer { refusing.remove() }
        let log = EventLog()
        #expect(throws: VaultWriteError.access(.unavailable)) {
            try CoordinatedVaultFile(url: url, presenter: nil).withExclusiveAccess { () throws(VaultWriteError) in log.add("ran") }
        }
        #expect(log.events.isEmpty)
    }

    @Test("A folder that cannot be written: the replace is refused as not permitted, the file is as it was")
    func readOnlyFolder() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let folder = sandbox.folder.appending(path: "locked")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "A.kdbx")
        try old.write(to: url)
        let path = folder.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path(percentEncoded: false))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path) }
        let file = CoordinatedVaultFile(url: url, presenter: nil)
        #expect(throws: VaultWriteError.replace(.notPermitted)) {
            try file.withExclusiveAccess { () throws(VaultWriteError) in
                do throws(VaultStorageError) { try file.replace(with: new) } catch { throw .replace(error) }
            }
        }
        #expect(try Data(contentsOf: url) == old)
    }

    @Test("A vault that is gone reads as not found")
    func missing() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let file = CoordinatedVaultFile(url: sandbox.folder.appending(path: "gone.kdbx"), presenter: nil)
        #expect(throws: VaultWriteError.currentFileUnreadable(.notFound)) {
            try file.withExclusiveAccess { () throws(VaultWriteError) in
                do throws(VaultStorageError) { _ = try file.read() } catch { throw .currentFileUnreadable(error) }
            }
        }
    }

    @Test("Outside the access nothing is read or written: there is no uncoordinated way to the file")
    func outsideAccess() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx")
        let file = CoordinatedVaultFile(url: url, presenter: nil)
        file.withExclusiveAccessForTest {}
        #expect(throws: VaultStorageError.self) { try file.read() }
        #expect(throws: VaultStorageError.self) { try file.replace(with: new) }
        #expect(try Data(contentsOf: url) == Data(repeating: 1, count: 100))
    }

    @Test("The bytes read are in the app's own memory, not mapped from a file another program may replace")
    func notMapped() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx", bytes: 1 << 20)
        #expect(Self.isFileBacked(try Data(contentsOf: url, options: .mappedIfSafe)), "the check sees a mapping")
        #expect(!Self.isFileBacked(try VaultFileSnapshot(coordinated: url).contents))
    }

    /// Whether the memory under `data` is paged from a file (`vm_region_extended_info.external_pager`, mach/vm_region.h).
    private static func isFileBacked(_ data: Data) -> Bool {
        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return false }
            var address = vm_address_t(UInt(bitPattern: base))
            var size = vm_size_t(0)
            var info = vm_region_extended_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<vm_region_extended_info_data_t>.size / MemoryLayout<Int32>.size)
            var object = mach_port_t(0)
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: Int32.self, capacity: Int(count)) {
                    vm_region_64(mach_task_self_, &address, &size, VM_REGION_EXTENDED_INFO, $0, &count, &object)
                }
            }
            #expect(result == KERN_SUCCESS)
            return info.external_pager != 0
        }
    }
}

extension CoordinatedVaultFile {
    /// An access that must be granted, with a body that does not throw.
    func withExclusiveAccessForTest(_ body: () -> Void) {
        do {
            try withExclusiveAccess { () throws(VaultWriteError) in body() }
        } catch {
            Issue.record("access refused: \(error)")
        }
    }
}
