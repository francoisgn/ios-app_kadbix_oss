// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Backups as files of one local folder, one folder per vault in the app's private container (docs/DECISIONS.md
/// `storage.backups_in_engine`; owner note on #40). The engine writes only here: the user's vault file goes through
/// the app's coordinated `VaultFile`. A file is named `backup-<milliseconds since 1970>-<UUID>.kdbx`: the name carries
/// the date, so the listing does not depend on file-system dates, and the UUID makes it unique; other files in the
/// folder are ignored. ADR 0004 names no scheme: this one is the store's own.
public struct DirectoryBackupStore: VaultBackupStore {
    public let directory: URL
    /// How each backup is written: `.atomic` (never a half-written backup); the app adds `.completeFileProtection` and
    /// excludes the folder from device backups (LOT-041 part 2, owner note on #40).
    public let writingOptions: Data.WritingOptions
    private let makeUUID: () -> UUID

    public init(directory: URL, writingOptions: Data.WritingOptions = .atomic) {
        self.init(directory: directory, writingOptions: writingOptions, makeUUID: { UUID() })
    }

    /// Tests draw the UUID.
    init(directory: URL, writingOptions: Data.WritingOptions = .atomic, makeUUID: @escaping () -> UUID) {
        self.directory = directory
        self.writingOptions = writingOptions
        self.makeUUID = makeUUID
    }

    /// Writes a new file; a name already in use is refused, never overwritten (a UUID collision, or a store drawing
    /// the same UUID twice).
    public func add(_ contents: Data, created: Date) throws(VaultStorageError) -> VaultBackup {
        let milliseconds = Int64((created.timeIntervalSince1970 * 1_000).rounded())
        let name = "\(Self.prefix)\(milliseconds)-\(makeUUID().uuidString)\(Self.suffix)"
        let url = directory.appending(path: name)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw VaultStorageError(error)
        }
        guard !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            throw .failed("backup name in use")
        }
        do {
            try contents.write(to: url, options: writingOptions)
        } catch {
            throw VaultStorageError(error)
        }
        return VaultBackup(id: name, created: Self.date(milliseconds), size: contents.count)
    }

    /// The backups in the folder, oldest first; none when the folder does not exist yet.
    public func list() throws(VaultStorageError) -> [VaultBackup] {
        let path = directory.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        do {
            let names = try FileManager.default.contentsOfDirectory(atPath: path)
            return try names.compactMap { name in
                guard let created = Self.created(name) else { return nil }
                let size = try directory.appending(path: name).resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                return VaultBackup(id: name, created: created, size: size)
            }.sorted { ($0.created, $0.id) < ($1.created, $1.id) }
        } catch {
            throw VaultStorageError(error)
        }
    }

    public func contents(of backup: VaultBackup) throws(VaultStorageError) -> Data {
        let url = try url(of: backup)
        do {
            return try Data(contentsOf: url)
        } catch {
            throw VaultStorageError(error)
        }
    }

    public func remove(_ backup: VaultBackup) throws(VaultStorageError) {
        let url = try url(of: backup)
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw VaultStorageError(error)
        }
    }

    static let prefix = "backup-"
    static let suffix = ".kdbx"

    /// Only a name this store writes resolves (no path separator, no `..`): nothing outside the folder is touched.
    private func url(of backup: VaultBackup) throws(VaultStorageError) -> URL {
        guard Self.created(backup.id) != nil else { throw .notFound }
        return directory.appending(path: backup.id)
    }

    private static func date(_ milliseconds: Int64) -> Date {
        Date(timeIntervalSince1970: Double(milliseconds) / 1_000)
    }

    /// The date in a backup's name; nil for a name this store does not write.
    private static func created(_ name: String) -> Date? {
        guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { return nil }
        let middle = name.dropFirst(prefix.count).dropLast(suffix.count)
        guard let dash = middle.firstIndex(of: "-"), UUID(uuidString: String(middle[middle.index(after: dash)...])) != nil,
              middle[..<dash].allSatisfy(\.isASCII), let milliseconds = Int64(middle[..<dash]), milliseconds >= 0
        else { return nil }
        return date(milliseconds)
    }
}
