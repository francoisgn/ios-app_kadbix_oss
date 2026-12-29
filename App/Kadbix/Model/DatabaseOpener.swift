// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// What an outline row is and which object it shows, so the row keeps its identity (and a group its expanded state)
/// when rows are added or removed around it (LOT-040, #39). `occurrence` counts the earlier rows of the same listing
/// with the same kind and UUID: a malformed file may repeat a UUID, and ids stay unique (review round 2 of #118).
struct OutlineRowID: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case group, entry, recycleBin }
    let kind: Kind
    let uuid: UUID
    let occurrence: Int
}

/// One line of a group's listing, in the order shown: subgroups, entries, then the recycle bin (#113).
struct OutlineRow: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case group(DatabaseOutline)
        case entry(DatabaseOutline.EntryRow)
        case recycleBin(DatabaseOutline)
    }

    let id: OutlineRowID
    let kind: Kind

    /// The rows of a listing, in order, each with its stable id.
    static func listing(_ kinds: [Kind]) -> [OutlineRow] {
        var seen: [OutlineRowID: Int] = [:]
        return kinds.map { kind in
            let key = OutlineRowID(kind: kind.idKind, uuid: kind.uuid, occurrence: 0)
            let occurrence = seen[key, default: 0]
            seen[key] = occurrence + 1
            return OutlineRow(id: OutlineRowID(kind: key.kind, uuid: key.uuid, occurrence: occurrence), kind: kind)
        }
    }
}

extension OutlineRow.Kind {
    var idKind: OutlineRowID.Kind {
        switch self {
        case .group: .group
        case .entry: .entry
        case .recycleBin: .recycleBin
        }
    }

    var uuid: UUID {
        switch self {
        case .group(let group), .recycleBin(let group): group.id
        case .entry(let entry): entry.id
        }
    }
}

/// What the first screen lists of an opened database: group names and entry titles, no secret (AGENTS.md §3.8).
struct DatabaseOutline: Identifiable, Equatable, Sendable {
    /// An entry, by its title.
    struct EntryRow: Identifiable, Equatable, Sendable {
        let id: UUID
        let title: String
        /// The engine's entry, for its detail screen (LOT-025); dropped with the outline when the vault locks.
        let entry: Entry
        /// The entry's searched values, folded once per outline (LOT-024, docs/PERFORMANCE.md search budget); nil when a
        /// search leaves its group out.
        let searchText: EntrySearch.Text?

        init(id: UUID, title: String, entry: Entry, isSearched: Bool) {
            self.id = id
            self.title = title
            self.entry = entry
            searchText = isSearched ? EntrySearch.Text(entry) : nil
        }

        /// Rows compare by what the list shows (the entry holds secrets and is not compared).
        static func == (lhs: EntryRow, rhs: EntryRow) -> Bool { lhs.id == rhs.id && lhs.title == rhs.title }
    }

    let id: UUID
    let name: String
    /// The database's name (`Meta.DatabaseName`) on the outline of the root; empty on subgroups and when unnamed.
    let databaseName: String
    let entries: [EntryRow]
    /// Subgroups in document order, the recycle bin excepted.
    let groups: [DatabaseOutline]
    /// The recycle bin, when it is a child of this group (#113): listed apart, after the groups and the entries.
    /// Held in an array of zero or one (a struct cannot hold an optional of itself).
    private let recycleBins: [DatabaseOutline]
    var recycleBin: DatabaseOutline? { recycleBins.first }

    /// The outline of a group of the engine's model, children in document order; the group `recycleBin` names is put
    /// apart (KDBX `Meta.RecycleBinUUID`: deleted entries and groups are moved there, a soft delete). A search looks in the
    /// entries of a group by its `EnableSearching`, inherited from its parent (LOT-024), and never in the bin nor
    /// below it (`isInBin`), whatever the settings there.
    init(_ group: Group, databaseName: String = "", recycleBin: UUID? = nil, parentSearchable: Bool = true, isInBin: Bool = false) {
        id = group.uuid
        name = group.name
        self.databaseName = databaseName
        let searchable = !isInBin && group.enableSearching.resolved(parent: parentSearchable)
        entries = group.entries.map { EntryRow(id: $0.uuid, title: $0.field("Title")?.value.text ?? "", entry: $0, isSearched: searchable) }
        // Only the first group with the bin's UUID is the bin: another one (a malformed or merged file) stays a
        // group, so nothing disappears from the outline (review round 1).
        let binIndex = group.groups.firstIndex { $0.uuid == recycleBin }
        groups = group.groups.indices.filter { $0 != binIndex }
            .map { DatabaseOutline(group.groups[$0], recycleBin: recycleBin, parentSearchable: searchable, isInBin: isInBin) }
        recycleBins = binIndex.map { [DatabaseOutline(group.groups[$0], isInBin: true)] } ?? []
    }

    /// The outline of a whole database: its root, its name and its recycle bin.
    init(database: Database) {
        self.init(database.root, databaseName: database.meta.databaseName, recycleBin: Self.recycleBinID(database.meta))
    }

    /// The listing without the recycle bin, for a list that shows the bin apart (#129).
    var rowsWithoutRecycleBin: [OutlineRow] {
        rows.filter { if case .recycleBin = $0.kind { false } else { true } }
    }

    /// The listing of this group, in display order: the view only walks it.
    var rows: [OutlineRow] {
        let kinds = groups.map(OutlineRow.Kind.group) + entries.map(OutlineRow.Kind.entry)
            + recycleBins.map(OutlineRow.Kind.recycleBin)
        return OutlineRow.listing(kinds)
    }

    /// The recycle bin's group: `RecycleBinUUID` when the bin is enabled (an absent `RecycleBinEnabled` reads as
    /// enabled, at the call site); none while the UUID is zero (the bin is not created yet) or absent. Sources: the
    /// engine's `Meta` (`Database.swift`, read from the XML).
    /// The bin of a database's `Meta`: an absent `RecycleBinEnabled` reads as enabled (review round 3).
    static func recycleBinID(_ meta: Meta) -> UUID? {
        recycleBinID(enabled: meta.recycleBinEnabled ?? true, uuid: meta.recycleBinUUID)
    }

    static func recycleBinID(enabled: Bool, uuid: UUID?) -> UUID? {
        guard enabled, let uuid, uuid != UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)) else {
            return nil
        }
        return uuid
    }

    /// An entry anywhere in this group or below (the recycle bin included).
    func entry(_ id: UUID) -> EntryRow? {
        if let row = entries.first(where: { $0.id == id }) { return row }
        for child in groups + recycleBins {
            if let row = child.entry(id) { return row }
        }
        return nil
    }

    /// The title of the open vault (#114): the database's name, else the file's name without its extension; never
    /// the root group's name, which KeePassXC calls "Root" (« Racine »).
    func title(fileURL: URL?) -> String {
        let name = databaseName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.isEmpty else { return name }
        return fileURL?.deletingPathExtension().lastPathComponent ?? ""
    }
}

/// Why a database did not open, as the user is told it (one message per case).
enum DatabaseOpenError: Error, Equatable, Sendable {
    /// The header MAC does not match: almost always a wrong password (the engine cannot tell it from tampering).
    case wrongPassword
    /// Not a KDBX file: no KeePass signature, or shorter than one.
    case notADatabase
    /// A format, cipher, KDF or inner stream this version does not read yet (KeePass 1.x KDB included).
    case unsupported
    /// The KDF asks for more memory than this device gives the app (lesson K1).
    case kdfMemoryAboveLimit
    /// The file, or the decrypted database, exceeds a limit the app sets for this device (size, XML size or depth).
    case tooLarge
    /// Opening was cancelled (the user locked or chose another file: the screen already shows that state).
    case cancelled
    /// The file is damaged (header, blocks, XML), or the platform crypto failed.
    case damaged
    /// The file cannot be read (provider error, permission, not downloaded).
    case unreadable
    /// The key file cannot be read (moved, not downloaded, permission).
    case keyFileUnreadable
    /// The key file is not a usable key file (empty, too large, malformed XML key file, damaged).
    case keyFileInvalid
}

extension DatabaseOpenError {
    /// A key file that could not be used.
    init(keyFile error: KeyFileError) {
        self = error == .unreadable ? .keyFileUnreadable : .keyFileInvalid
    }
}

/// Opens a database file for the app: the engine's `KDBXDatabase.open` with limits chosen for this device.
enum DatabaseOpener {
    /// Share of the device memory the Argon2 matrix may take: 1/4 leaves room for the app, the decrypted payload and
    /// the system (lesson K1; Apple publishes no per-app memory figure, docs/research/PLATFORM.md §memory).
    static let argon2MemoryShare: UInt64 = 4
    /// Largest decompressed payload: 512 MiB, far above any KeePass database with attachments people keep on a phone,
    /// far below what would exhaust memory (GZip bomb).
    static let maximumDecompressedBytes = 512 << 20

    /// Largest vault file loaded or written: the same limit (owner decision on #282, docs/DECISIONS.md storage.vault_size).
    static let maximumFileBytes = maximumDecompressedBytes
    /// Deepest XML nesting: the engine's default, what libxml2 accepts without its "huge" option (KDBXOpenOptions).
    static let maximumXMLDepth = 256

    /// Explicit open limits (lesson K1): the engine has no default for the memory and the cancellation.
    static func options(
        physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory,
        shouldCancel: @escaping @Sendable () -> Bool = { Task.isCancelled }
    ) -> KDBXOpenOptions {
        KDBXOpenOptions(
            argon2MemoryCeilingBytes: min(physicalMemory / argon2MemoryShare, Argon2Parameters.maximumMemoryBytes),
            maximumDecompressedBytes: maximumDecompressedBytes,
            maximumXMLDepth: maximumXMLDepth,
            shouldCancel: shouldCancel)
    }

    /// The passwords to try for what the user typed. An empty field with a key file is ambiguous: the vault may have
    /// no password (key file only) or an empty one, two different composite keys (lesson K11, CompositeKey). No
    /// password is tried first (the usual case), then the empty one; a wrong key costs two key derivations only then.
    static func passwordAttempts(typed: String, hasKeyFile: Bool) -> [String?] {
        guard hasKeyFile, typed.isEmpty else { return [typed] }
        return [nil, ""]
    }

    /// Opens `data` with a password and an optional key file, and returns its outline.
    static func open(
        _ data: Data, password: String, keyFile: KeyFile? = nil, options: KDBXOpenOptions
    ) throws(DatabaseOpenError) -> DatabaseOutline {
        DatabaseOutline(database: try openDatabase(data, password: password, keyFile: keyFile, options: options))
    }

    /// Opens `data` with a password and an optional key file, and returns the database (the editors change it, LOT-040).
    static func openDatabase(
        _ data: Data, password: String, keyFile: KeyFile? = nil, options: KDBXOpenOptions
    ) throws(DatabaseOpenError) -> Database {
        try openWithKey(data, password: password, keyFile: keyFile, options: options).database
    }

    /// Same, with the key that opened it: of the passwords tried (`passwordAttempts`), the one a save must use again.
    static func openWithKey(
        _ data: Data, password: String, keyFile: KeyFile? = nil, options: KDBXOpenOptions
    ) throws(DatabaseOpenError) -> (database: Database, key: CompositeKey) {
        for attempt in passwordAttempts(typed: password, hasKeyFile: keyFile != nil) {
            let key: CompositeKey
            do {
                key = try CompositeKey(password: attempt, keyFile: keyFile)
            } catch {
                // Unreachable: every attempt has a password or a key file (lesson K11); no `try!` (AGENTS.md §3.4).
                throw .damaged
            }
            do {
                return (try KDBXDatabase.open(data, key: key, options: options), key)
            } catch {
                let mapped = DatabaseOpenError(error)
                guard mapped == .wrongPassword else { throw mapped }
            }
        }
        throw .wrongPassword
    }
}
