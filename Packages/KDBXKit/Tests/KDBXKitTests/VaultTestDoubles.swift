// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit

/// A vault file in memory, with a failure injectable at each operation. It records what the writer did, and whether
/// each read and replace happened inside the exclusive access (part 2: inside one coordinated write).
final class MemoryVaultFile: RemovableVaultFile {
    /// What a replace does to the stored bytes.
    enum WriteBehaviour {
        /// Stores the bytes.
        case stores
        /// Reports success and keeps the old bytes (a provider that drops the write, PLATFORM.md §4 Google Drive).
        case drops
        /// Reports success and stores other bytes, every time.
        case corrupts
        /// The first replace stores other bytes, the next ones store what they are given.
        case corruptsOnce
    }

    var contents: Data
    var modificationDate: Date
    var writeBehaviour = WriteBehaviour.stores
    /// The error of the n-th read (0-based), when set.
    var readFailures: [Int: VaultStorageError] = [:]
    var replaceFailure: VaultStorageError?
    var accessFailure: VaultStorageError?
    var removeFailure: VaultStorageError?
    private(set) var isRemoved = false
    private(set) var log: [String] = []
    private let lock = NSLock()
    private var inside = false
    private var reads = 0
    private var replaces = 0

    init(contents: Data, modificationDate: Date = Date(timeIntervalSince1970: 1_000)) {
        self.contents = contents
        self.modificationDate = modificationDate
    }

    /// The file as it stands, without counting as a read of the writer.
    var fingerprint: VaultFingerprint {
        VaultFingerprint(contents: contents, modificationDate: modificationDate)
    }

    func withExclusiveAccess<T>(_ body: () throws(VaultWriteError) -> T) throws(VaultWriteError) -> T {
        if let accessFailure { throw .access(accessFailure) }
        // A real lock, as a file coordinator is: a second writer waits here until the first leaves.
        lock.lock()
        defer { lock.unlock() }
        log.append("begin")
        inside = true
        defer {
            inside = false
            log.append("end")
        }
        return try body()
    }

    func read() throws(VaultStorageError) -> VaultFileSnapshot {
        defer { reads += 1 }
        log.append(inside ? "read" : "read outside")
        if let failure = readFailures[reads] { throw failure }
        return VaultFileSnapshot(contents: contents, modificationDate: modificationDate)
    }

    func replace(with contents: Data) throws(VaultStorageError) {
        defer { replaces += 1 }
        log.append(inside ? "replace" : "replace outside")
        if let replaceFailure { throw replaceFailure }
        modificationDate += 1
        switch writeBehaviour {
        case .stores: self.contents = contents
        case .drops: break
        case .corrupts: self.contents = Data(contents.reversed())
        case .corruptsOnce: self.contents = replaces == 0 ? Data(contents.reversed()) : contents
        }
    }

    func remove() throws(VaultStorageError) {
        log.append(inside ? "remove" : "remove outside")
        if let removeFailure { throw removeFailure }
        isRemoved = true
    }
}

/// A backup store in memory, with failures injectable.
final class MemoryBackupStore: VaultBackupStore {
    private(set) var items: [(backup: VaultBackup, contents: Data)] = []
    var addFailure: VaultStorageError?
    var listFailure: VaultStorageError?
    var removeFailure: VaultStorageError?
    /// `contents(of:)` gives other bytes than were added (a store that lost or garbled the copy).
    var garblesContents = false
    /// `contents(of:)` throws this for the backups it returns an error for.
    var contentsFailure: (VaultBackup) -> VaultStorageError? = { _ in nil }
    private(set) var adds = 0

    func add(_ contents: Data, created: Date) throws(VaultStorageError) -> VaultBackup {
        if let addFailure { throw addFailure }
        adds += 1
        let backup = VaultBackup(id: UUID().uuidString, created: created, size: contents.count)
        items.append((backup, contents))
        return backup
    }

    /// Called on each `list()` with its 0-based count, before the listing (to interleave another writer).
    var onList: ((Int) -> Void)?
    private var lists = 0

    func list() throws(VaultStorageError) -> [VaultBackup] {
        defer { lists += 1 }
        onList?(lists)
        if let listFailure { throw listFailure }
        return items.map(\.backup)
    }

    func contents(of backup: VaultBackup) throws(VaultStorageError) -> Data {
        if let failure = contentsFailure(backup) { throw failure }
        guard let item = items.first(where: { $0.backup.id == backup.id }) else { throw .notFound }
        return garblesContents ? Data(item.contents.reversed()) : item.contents
    }

    func remove(_ backup: VaultBackup) throws(VaultStorageError) {
        if let removeFailure { throw removeFailure }
        items.removeAll { $0.backup.id == backup.id }
    }
}
