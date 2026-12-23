// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// LOT-041 part 2 (#40): the app's vault file. One coordinated write around the whole protocol, balanced access, an
/// atomic replace, errors as the engine names them. These tests wait for the file on the threads Swift gives them, few
/// and shared: hence one at a time, each with its own exclusion.
@Suite("Coordinated vault file", .serialized, .timeLimit(.minutes(2)))
struct CoordinatedVaultFileTests {
    private let old = Data(repeating: 1, count: 100_000)
    private let new = Data(repeating: 2, count: 90_000)

    @Test("Inside the access: the file reads, is replaced, and reads back with its new date")
    func readReplaceRead() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx", bytes: 100_000)
        let past = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: url.path(percentEncoded: false))
        let file = CoordinatedVaultFile(url: url, presenter: nil, exclusion: SaveExclusion())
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
        let file = CoordinatedVaultFile(url: url, presenter: nil, exclusion: SaveExclusion())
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
        let file = CoordinatedVaultFile(url: url, presenter: nil, exclusion: SaveExclusion())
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
            let file = CoordinatedVaultFile(url: url, presenter: nil, exclusion: SaveExclusion())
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
        let file = CoordinatedVaultFile(url: url, presenter: nil, exclusion: SaveExclusion())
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
            let file = CoordinatedVaultFile(url: url, presenter: nil, exclusion: SaveExclusion())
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
    func balancedScope() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx")
        let counter = ScopeCounter()
        let (scope, exclusion) = (counter.scope(), SaveExclusion())
        let file = CoordinatedVaultFile(url: url, presenter: nil, scope: scope, exclusion: exclusion)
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
        // Nor does a failed access keep the next save out, on whatever thread it runs.
        let log = EventLog()
        refusing.remove()
        DispatchQueue.global().async {
            CoordinatedVaultFile(url: url, presenter: nil, scope: scope, exclusion: exclusion)
                .withExclusiveAccessForTest { log.add("next save") }
        }
        #expect(await log.wait(for: "next save"))
        let refused = ScopeCounter()
        let container = try sandbox.file("B.kdbx")
        CoordinatedVaultFile(
            url: container, presenter: nil, scope: refused.scope(grants: false), exclusion: SaveExclusion()
        ).withExclusiveAccessForTest {}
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
            try CoordinatedVaultFile(url: url, presenter: nil, exclusion: SaveExclusion())
                .withExclusiveAccess { () throws(VaultWriteError) in log.add("ran") }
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
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path) }
        let file = CoordinatedVaultFile(url: url, presenter: nil, exclusion: SaveExclusion())
        #expect(throws: VaultWriteError.replace(.notPermitted)) {
            try file.withExclusiveAccess { () throws(VaultWriteError) in
                do throws(VaultStorageError) { try file.replace(with: new) } catch { throw .replace(error) }
            }
        }
        #expect(try Data(contentsOf: url) == old)
    }

    @Test("The replace keeps the file's permissions", arguments: [0o600, 0o644, 0o444])
    func permissions(mode: Int) throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx")
        let path = url.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: path)
        let file = CoordinatedVaultFile(url: url, presenter: nil, exclusion: SaveExclusion())
        try file.withExclusiveAccess { () throws(VaultWriteError) in
            do throws(VaultStorageError) { try file.replace(with: new) } catch { throw .replace(error) }
        }
        #expect(try Data(contentsOf: url) == new)
        #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == mode)
    }

    @Test("A vault that is gone reads as not found")
    func missing() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let file = CoordinatedVaultFile(url: sandbox.folder.appending(path: "gone.kdbx"), presenter: nil, exclusion: SaveExclusion())
        #expect(throws: VaultWriteError.currentFileUnreadable(.notFound)) {
            try file.withExclusiveAccess { () throws(VaultWriteError) in
                do throws(VaultStorageError) { _ = try file.read() } catch { throw .currentFileUnreadable(error) }
            }
        }
    }

    @Test("A file at the limit is read, one byte above it is not; a link is measured by its target (#282)")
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

    @Test("Bytes above the limit are not written: the app could neither read them back nor open them again (#282)")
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

    @Test("Outside the access nothing is read or written: there is no uncoordinated way to the file")
    func outsideAccess() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try sandbox.file("A.kdbx")
        let file = CoordinatedVaultFile(url: url, presenter: nil, exclusion: SaveExclusion())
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

/// NSFileCoordinator.h exempts coordinators "instantiated with the same NSFilePresenter" from waiting for one another,
/// and our saves all take the open vault's (review round 1 of #277): the app excludes them itself.
@Suite("One save at a time", .serialized, .timeLimit(.minutes(2)))
struct SaveExclusionTests {
    /// How the second access names the file and which presenter it takes.
    enum Second: CaseIterable, Sendable { case samePresenter, noPresenter, otherPresenter, otherName }

    @Test("A second access of the app waits for the first, whatever its presenter and however it names the file",
          arguments: Second.allCases)
    func secondWaits(second: Second) async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try VaultPresenterTests.uniqueFile(sandbox)
        let link = sandbox.folder.appending(path: "\(UUID().uuidString)-link.kdbx")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        let presenter = VaultPresenter(url: url) {}
        presenter.start()
        defer { presenter.stop() }
        let other = VaultPresenter(url: url) {}
        let log = EventLog()
        // The second is either in, or known to wait: no timing.
        let advanced = Meeting("the second access")
        let exclusion = SaveExclusion(onWait: { advanced.signal() })
        DispatchQueue.global().async {
            let first = CoordinatedVaultFile(url: url, presenter: presenter, exclusion: exclusion)
            first.withExclusiveAccessForTest {
                log.add("first in")
                DispatchQueue.global().async {
                    let taken: VaultPresenter? = switch second {
                    case .samePresenter, .otherName: presenter
                    case .noPresenter: nil
                    case .otherPresenter: other
                    }
                    let file = CoordinatedVaultFile(
                        url: second == .otherName ? link : url, presenter: taken, exclusion: exclusion)
                    file.withExclusiveAccessForTest {
                        log.add("second in")
                        advanced.signal()
                    }
                    log.add("done")
                }
                advanced.wait()
                log.add("first out")
            }
        }
        #expect(await log.wait(for: "done"))
        #expect(log.events == ["first in", "first out", "second in", "done"])
    }

    @Test("Every vault file of the app shares one exclusion")
    func shared() {
        let (one, two) = (URL(filePath: "/one.kdbx"), URL(filePath: "/two.kdbx"))
        #expect(CoordinatedVaultFile(url: one, presenter: nil).exclusion === SaveExclusion.shared)
        #expect(CoordinatedVaultFile(url: two, presenter: nil).exclusion === SaveExclusion.shared)
    }

    @Test("An access inside an access is an error, not a deadlock; the outer one goes on")
    func nested() throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try VaultPresenterTests.uniqueFile(sandbox)
        let presenter = VaultPresenter(url: url) {}
        let exclusion = SaveExclusion()
        let file = CoordinatedVaultFile(url: url, presenter: presenter, exclusion: exclusion)
        let inner = CoordinatedVaultFile(url: url, presenter: presenter, exclusion: exclusion)
        let log = EventLog()
        file.withExclusiveAccessForTest {
            #expect(throws: VaultWriteError.access(.failed("nested access"))) {
                try inner.withExclusiveAccess { () throws(VaultWriteError) in log.add("nested") }
            }
            #expect(throws: Never.self) { try file.read() }
        }
        #expect(log.events.isEmpty)
        file.withExclusiveAccessForTest { log.add("later") }
        #expect(log.events == ["later"])
    }

    @Test("An open's coordinated read waits for a save under way, and gets the saved bytes, never those in between")
    func openWaitsForSave() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let url = try VaultPresenterTests.uniqueFile(sandbox)
        let presenter = VaultPresenter(url: url) {}
        presenter.start()
        defer { presenter.stop() }
        let log = EventLog()
        let (inside, whole) = (Data("between two steps".utf8), Data("saved".utf8))
        DispatchQueue.global().async {
            let file = CoordinatedVaultFile(url: url, presenter: presenter, exclusion: SaveExclusion())
            file.withExclusiveAccessForTest {
                try? file.replace(with: inside)
                log.add("saving")
                // The read below would end within this time if it did not wait.
                Thread.sleep(forTimeInterval: StorageTests.pause)
                log.add("saved")
                try? file.replace(with: whole)
            }
        }
        #expect(await log.wait(for: "saving"))
        let read = try await CoordinatedRead.run(url) { url in
            log.add("read")
            return try? Data(contentsOf: url)
        }
        #expect(read == whole)
        #expect(log.events == ["saving", "saved", "read"])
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
