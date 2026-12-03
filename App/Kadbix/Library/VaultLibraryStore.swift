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

    func load() -> VaultLibrary {
        guard let data = try? Data(contentsOf: file) else { return VaultLibrary() }
        do {
            return try Self.decode(data)
        } catch {
            try? FileManager.default.removeItem(at: damagedCopy)
            try? FileManager.default.copyItem(at: file, to: damagedCopy)
            return VaultLibrary()
        }
    }

    func save(_ library: VaultLibrary) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.encode(library).write(to: file, options: [.atomic, .completeFileProtection])
    }

    static func encode(_ library: VaultLibrary) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(StoredLibrary(library))
    }

    static func decode(_ data: Data) throws -> VaultLibrary {
        let decoder = JSONDecoder()
        return try decoder.decode(StoredLibrary.self, from: data).library
    }
}

/// The persisted form: every field optional on read.
private struct StoredLibrary: Codable {
    var version: Int?
    var records: [StoredRecord]?
    var sort: String?
    var showHidden: Bool?

    init(_ library: VaultLibrary) {
        version = VaultLibrary.currentVersion
        records = library.records.map(StoredRecord.init)
        sort = library.sort.rawValue
        showHidden = library.showHidden
    }

    var library: VaultLibrary {
        VaultLibrary(
            records: (records ?? []).compactMap(\.record),
            sort: sort.flatMap(VaultSort.init(rawValue:)) ?? .lastOpened,
            showHidden: showHidden ?? false)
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
    var isCloud: Bool?
    var pinOrder: Int?
    var isHidden: Bool?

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
    }

    /// A row needs its identity, bookmark and name; one without them cannot be reopened and is dropped.
    var record: VaultRecord? {
        guard let id, let key, let bookmark, let name else { return nil }
        return VaultRecord(
            id: id, key: key, bookmark: bookmark, name: name, location: location, lastOpened: lastOpened,
            lastModified: lastModified, fileSize: fileSize, isCloud: isCloud, pinOrder: pinOrder,
            isHidden: isHidden ?? false)
    }
}
