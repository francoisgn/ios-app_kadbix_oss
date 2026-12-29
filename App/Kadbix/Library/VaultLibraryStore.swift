// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Persists "My Vaults" as JSON in Application Support (dates as Foundation's default, seconds since 2001 as a
/// double: exact on a round trip). Tolerant by design (CONVENTIONS.md persistence): a newer or
/// older document reads (unknown fields ignored, missing ones defaulted, an unknown sort falls back); a damaged file
/// is kept aside and the list starts empty rather than failing the app. Holds no secret (no password, no key).
struct VaultLibraryStore: Sendable {
    let folder: URL

    var file: URL { folder.appending(path: "vaults.json") }
    var damagedCopy: URL { folder.appending(path: "vaults.damaged.json") }

    /// The app's store, in Application Support.
    static func app() -> VaultLibraryStore {
        VaultLibraryStore(folder: URL.applicationSupportDirectory.appending(path: "Kadbix"))
    }

    /// What a load found.
    enum Loaded: Equatable {
        /// The saved list (empty when there is no file yet, or when it was damaged and kept aside).
        case library(VaultLibrary)
        /// The file exists but cannot be read now (protected data locked, permission): do not save over it.
        case unreadable
    }

    func load() -> Loaded {
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { return .library(VaultLibrary()) }
        guard let data = try? Data(contentsOf: file) else { return .unreadable }
        do {
            let (library, lossy) = try Self.decodeReportingLoss(data)
            // Something did not decode and will be gone after the next save: keep the file as it was.
            if lossy { keepDamagedCopy() }
            return .library(library)
        } catch {
            keepDamagedCopy()
            return .library(VaultLibrary())
        }
    }

    func save(_ library: VaultLibrary) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.encode(library).write(to: file, options: Self.writeOptions)
    }

    /// Atomic, and unreadable while the device is locked (Data Protection "complete").
    static let writeOptions: Data.WritingOptions = [.atomic, .completeFileProtection]

    static func encode(_ library: VaultLibrary) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(StoredLibrary(library))
    }

    static func decode(_ data: Data) throws -> VaultLibrary {
        try decodeReportingLoss(data).library
    }

    /// The list, and whether some of the document was dropped (a row or the rows value that did not decode).
    static func decodeReportingLoss(_ data: Data) throws -> (library: VaultLibrary, lossy: Bool) {
        let stored = try JSONDecoder().decode(StoredLibrary.self, from: data)
        let library = stored.library
        return (library, stored.recordsUnreadable || library.records.count != stored.storedRowCount)
    }

    private func keepDamagedCopy() {
        try? FileManager.default.removeItem(at: damagedCopy)
        try? FileManager.default.copyItem(at: file, to: damagedCopy)
    }
}

/// The persisted form: every field optional on read, and a field or a row that does not decode is skipped, not fatal.
private struct StoredLibrary: Codable {
    var version: Int?
    var records: [StoredRecord]?
    var sort: String?
    var showHidden = false
    /// Added by #276: absent in older documents.
    var backupChores: [StoredChore]?
    /// Read side only: the rows value was present but not an array of objects.
    var recordsUnreadable = false
    /// Read side only: how many rows the document held, readable or not.
    var storedRowCount = 0

    private enum CodingKeys: String, CodingKey { case version, records, sort, showHidden, backupChores }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try? container.decodeIfPresent(Int.self, forKey: .version)
        let rows = try? container.decodeIfPresent([Lenient<StoredRecord>].self, forKey: .records)
        recordsUnreadable = container.contains(.records) && rows == nil
        storedRowCount = rows?.count ?? 0
        records = rows?.compactMap(\.value)
        sort = try? container.decodeIfPresent(String.self, forKey: .sort)
        showHidden = (try? container.decodeIfPresent(Bool.self, forKey: .showHidden)) ?? false
        backupChores = (try? container.decodeIfPresent([Lenient<StoredChore>].self, forKey: .backupChores))?.compactMap(\.value)
    }

    init(_ library: VaultLibrary) {
        version = VaultLibrary.currentVersion
        records = library.records.map(StoredRecord.init)
        sort = library.sort.rawValue
        showHidden = library.showHidden
        backupChores = library.backupChores.isEmpty ? nil : library.backupChores.map(StoredChore.init)
    }

    var library: VaultLibrary {
        VaultLibrary(
            records: (records ?? []).compactMap(\.record),
            sort: sort.flatMap(VaultSort.init(rawValue:)) ?? .lastOpened,
            showHidden: showHidden,
            backupChores: (backupChores ?? []).compactMap(\.chore))
    }
}

private struct StoredRecord: Codable {
    var id: UUID?
    var key: String?
    var bookmark: Data?
    var name: String?
    var location: String?
    var lastOpened: Date?
    var lastModified: Date?
    var fileSize: Int64?
    var isCloud = false
    var pinOrder: Int?
    var isHidden = false
    /// Added by LOT-023 part 2: absent in older documents (read as no key file).
    var keyFileBookmark: Data?
    /// Added by LOT-023 part 3: absent or unknown in other documents (read as "not asked").
    var biometrics: String?

    private enum CodingKeys: String, CodingKey {
        case id, key, bookmark, name, location, lastOpened, lastModified, fileSize, isCloud, pinOrder, isHidden
        case keyFileBookmark, biometrics
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func field<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
            try? container.decodeIfPresent(type, forKey: key)
        }
        id = field(UUID.self, .id)
        key = field(String.self, .key)
        bookmark = field(Data.self, .bookmark)
        name = field(String.self, .name)
        location = field(String.self, .location)
        lastOpened = field(Date.self, .lastOpened)
        lastModified = field(Date.self, .lastModified)
        fileSize = field(Int64.self, .fileSize)
        isCloud = field(Bool.self, .isCloud) ?? false
        pinOrder = field(Int.self, .pinOrder)
        isHidden = field(Bool.self, .isHidden) ?? false
        keyFileBookmark = field(Data.self, .keyFileBookmark)
        biometrics = field(String.self, .biometrics)
    }

    init(_ record: VaultRecord) {
        id = record.id
        key = record.key
        bookmark = record.bookmark
        name = record.name
        location = record.location
        lastOpened = record.lastOpened
        lastModified = record.lastModified
        fileSize = record.fileSize
        isCloud = record.isCloud
        pinOrder = record.pinOrder
        isHidden = record.isHidden
        keyFileBookmark = record.keyFileBookmark
        biometrics = record.biometrics?.rawValue
    }

    /// A row needs its identity, bookmark and name; one without them cannot be reopened and is dropped.
    var record: VaultRecord? {
        guard let id, let key, let bookmark, let name else { return nil }
        return VaultRecord(
            id: id, key: key, bookmark: bookmark, name: name, location: location, lastOpened: lastOpened,
            lastModified: lastModified, fileSize: fileSize, isCloud: isCloud, pinOrder: pinOrder,
            isHidden: isHidden, keyFileBookmark: keyFileBookmark,
            biometrics: biometrics.flatMap(BiometricChoice.init(rawValue:)))
    }
}

/// The action is written in full: a chore that lacks one, or whose destination does not read, is dropped, never taken for a
/// deletion.
private struct StoredChore: Codable {
    enum Action: String, Codable { case move, delete }

    var action: Action
    var from: UUID
    var into: UUID?

    init(_ chore: BackupChore) {
        action = chore.into == nil ? .delete : .move
        from = chore.from
        into = chore.into
    }

    var chore: BackupChore? {
        switch (action, into) {
        case (.move, let into?): BackupChore(from: from, into: into)
        case (.delete, nil): BackupChore(from: from, into: nil)
        case (.move, nil), (.delete, _?): nil
        }
    }
}

/// Decodes an element if it can, nil otherwise, so one bad element does not fail the array.
private struct Lenient<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}
