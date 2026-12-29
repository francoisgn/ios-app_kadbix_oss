// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// "My Vaults" list model (LOT-022, docs/DECISIONS.md ui.home): pinned vaults on top in their own order, the others by
/// the chosen sort, hidden ones only on demand, one row per file, and a persisted form that later versions still read.
@Suite("Vault library (My Vaults)")
struct VaultLibraryTests {
    static let day: TimeInterval = 86_400
    static let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// Opens three vaults: a (oldest, smallest), b, c (newest, largest).
    static func library() -> VaultLibrary {
        var library = VaultLibrary()
        for (index, name) in ["b.kdbx", "a.kdbx", "c.kdbx"].enumerated() {
            library.recordOpen(VaultFile(
                key: "/files/\(name)", bookmark: Data(name.utf8), name: name, location: "iCloud Drive",
                modified: origin.addingTimeInterval(Double(index) * day), size: Int64(1000 * (index + 1))),
                at: origin.addingTimeInterval(Double(["a.kdbx": 0, "b.kdbx": 1, "c.kdbx": 2][name] ?? 0) * day))
        }
        return library
    }

    static func names(_ records: [VaultRecord]) -> [String] { records.map(\.name) }

    @Test("Opening a vault adds one row; opening it again updates that row, not a second one")
    func recordOpenDeduplicates() {
        var library = Self.library()
        #expect(library.records.count == 3)
        let later = Self.origin.addingTimeInterval(10 * Self.day)
        let id = library.recordOpen(VaultFile(
            key: "/files/a.kdbx", bookmark: Data("new".utf8), name: "a.kdbx", location: "On My iPhone",
            modified: later, size: 42), at: later)
        #expect(library.records.count == 3)
        let record = library.records.first { $0.id == id }
        #expect(record?.lastOpened == later)
        #expect(record?.bookmark == Data("new".utf8))
        #expect(record?.location == "On My iPhone")
        #expect(record?.fileSize == 42)
    }

    @Test("Sorts: last opened (default, newest first), name, last modified (newest first), size (largest first)")
    func sorts() {
        var library = Self.library()
        #expect(library.sort == .lastOpened)
        #expect(Self.names(library.others) == ["c.kdbx", "b.kdbx", "a.kdbx"])
        library.sort = .name
        #expect(Self.names(library.others) == ["a.kdbx", "b.kdbx", "c.kdbx"])
        library.sort = .lastModified
        #expect(Self.names(library.others) == ["c.kdbx", "a.kdbx", "b.kdbx"])
        library.sort = .size
        #expect(Self.names(library.others) == ["c.kdbx", "a.kdbx", "b.kdbx"])
    }

    @Test("Pinned vaults sit on top in pin order, whatever the sort, and leave the other section")
    func pinned() throws {
        var library = Self.library()
        let vaultA = try #require(library.records.first { $0.name == "a.kdbx" }).id
        let vaultC = try #require(library.records.first { $0.name == "c.kdbx" }).id
        library.pin(vaultA)
        library.pin(vaultC)
        #expect(Self.names(library.pinned) == ["a.kdbx", "c.kdbx"])
        #expect(Self.names(library.others) == ["b.kdbx"])
        library.sort = .name
        #expect(Self.names(library.pinned) == ["a.kdbx", "c.kdbx"])
        library.movePinned(from: IndexSet(integer: 1), to: 0)
        #expect(Self.names(library.pinned) == ["c.kdbx", "a.kdbx"])
        library.unpin(vaultC)
        #expect(Self.names(library.pinned) == ["a.kdbx"])
        #expect(Set(Self.names(library.others)) == ["b.kdbx", "c.kdbx"])
        library.pin(vaultA)
        #expect(library.pinned.count == 1, "pinning twice keeps one entry")
    }

    @Test("Hidden vaults leave both sections unless 'show hidden' is on; remove deletes the row")
    func hideAndRemove() throws {
        var library = Self.library()
        let vaultB = try #require(library.records.first { $0.name == "b.kdbx" }).id
        let vaultA = try #require(library.records.first { $0.name == "a.kdbx" }).id
        library.pin(vaultA)
        library.setHidden(true, vaultB)
        library.setHidden(true, vaultA)
        #expect(library.pinned.isEmpty)
        #expect(Self.names(library.others) == ["c.kdbx"])
        library.showHidden = true
        #expect(Self.names(library.pinned) == ["a.kdbx"])
        #expect(Self.names(library.others).contains("b.kdbx"))
        library.remove(vaultB)
        #expect(!library.records.contains { $0.id == vaultB })
        #expect(library.records.count == 2)
    }

    @Test("Round trip through the store keeps every field")
    func roundTrip() throws {
        var library = Self.library()
        let vaultA = try #require(library.records.first { $0.name == "a.kdbx" }).id
        library.pin(vaultA)
        library.sort = .size
        library.showHidden = true
        let data = try VaultLibraryStore.encode(library)
        #expect(try VaultLibraryStore.decode(data) == library)
    }

    @Test("Tolerant decoding: a minimal document, unknown fields and an unknown sort all read (persistence rule)")
    func tolerantDecoding() throws {
        let minimal = try VaultLibraryStore.decode(Data(#"{"version":1}"#.utf8))
        #expect(minimal == VaultLibrary())
        let future = try VaultLibraryStore.decode(Data("""
            {"version": 7, "sort": "colour", "futureField": [1, 2],
             "records": [{"id": "7E3C9B7A-3E0D-4F43-9D10-6A2C0D2D1E11", "key": "/x.kdbx", "name": "x.kdbx",
                          "bookmark": "AAEC", "futureRecordField": true}]}
            """.utf8))
        #expect(future.sort == .lastOpened)
        #expect(future.records.count == 1)
        #expect(future.records.first?.name == "x.kdbx")
        #expect(future.records.first?.isHidden == false)
        #expect(future.records.first?.pinOrder == nil)
    }

    @Test("The store survives a missing or damaged file: empty list, damaged copy kept aside")
    func storeOnDisk() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vault-library-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = VaultLibraryStore(folder: folder)
        #expect(store.load() == .library(VaultLibrary()))
        let library = Self.library()
        try store.save(library)
        #expect(store.load() == .library(library))
        #expect(VaultLibraryStore.writeOptions.contains(.completeFileProtection))
        // The simulator reports no protection class; a device does, and must say "complete".
        let protection = try FileManager.default.attributesOfItem(atPath: store.file.path(percentEncoded: false))[.protectionKey]
        if let protection { #expect(protection as? FileProtectionType == .complete) }
        try Data("not json".utf8).write(to: store.file)
        #expect(store.load() == .library(VaultLibrary()))
        #expect(FileManager.default.fileExists(atPath: store.damagedCopy.path(percentEncoded: false)))
    }

    @Test("No secret in the persisted form: only names, places, dates, sizes and bookmarks")
    func noSecret() throws {
        let json = try #require(String(data: VaultLibraryStore.encode(Self.library()), encoding: .utf8))
        for word in ["password", "key file", "keyFile", "secret"] {
            #expect(!json.localizedCaseInsensitiveContains(word), "\(word)")
        }
    }

    @Test("A file that exists but cannot be read is 'unreadable', never an empty list (it must not be saved over)")
    func unreadable() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vault-library-\(UUID().uuidString)")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: folder.appending(path: "vaults.json").path)
            try? FileManager.default.removeItem(at: folder)
        }
        let store = VaultLibraryStore(folder: folder)
        try store.save(Self.library())
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: store.file.path(percentEncoded: false))
        #expect(store.load() == .unreadable)
    }

    @Test("One bad value or one bad row does not empty the list")
    func lenientRows() throws {
        let decoded = try VaultLibraryStore.decode(Data("""
            {"version": 1, "sort": "name", "records": [
              {"id": "7E3C9B7A-3E0D-4F43-9D10-6A2C0D2D1E11", "key": "/a.kdbx", "name": "a.kdbx", "bookmark": "AAEC",
               "pinOrder": "first", "fileSize": "big"},
              {"id": "not-a-uuid", "key": "/b.kdbx", "name": "b.kdbx", "bookmark": "AAEC"},
              {"id": "8E3C9B7A-3E0D-4F43-9D10-6A2C0D2D1E12", "key": "/c.kdbx", "name": "c.kdbx", "bookmark": "AAEC"}
            ]}
            """.utf8))
        #expect(decoded.sort == .name)
        #expect(Self.names(decoded.records) == ["a.kdbx", "c.kdbx"], "the row with a bad id is dropped, the others stay")
        #expect(decoded.records.first?.pinOrder == nil)
        #expect(decoded.records.first?.fileSize == nil)
    }

    @Test("An open that started from a row updates that row, even when the file was renamed or relocated")
    func openFromRow() throws {
        var library = Self.library()
        let vaultA = try #require(library.records.first { $0.name == "a.kdbx" }).id
        library.pin(vaultA)
        let renamed = VaultFile(key: "/files/renamed.kdbx", bookmark: Data("r".utf8), name: "renamed.kdbx",
                                location: "iCloud Drive", modified: nil, size: nil)
        #expect(library.recordOpen(renamed, at: Self.origin, row: vaultA) == vaultA)
        #expect(library.records.count == 3)
        #expect(library.records.first { $0.id == vaultA }?.name == "renamed.kdbx")
        #expect(library.pinned.map(\.id) == [vaultA], "the row keeps its pin")
        // Relocating a row onto a file that already has another row merges them.
        let vaultB = try #require(library.records.first { $0.name == "b.kdbx" }).id
        let onB = VaultFile(key: "/files/b.kdbx", bookmark: Data("b2".utf8), name: "b.kdbx", location: nil, modified: nil, size: nil)
        #expect(library.recordOpen(onB, at: Self.origin, row: vaultA) == vaultA)
        #expect(!library.records.contains { $0.id == vaultB })
        #expect(library.records.count == 2)
    }

    @Test("Reordering pinned vaults keeps hidden pinned vaults in their places")
    func reorderWithHiddenPins() throws {
        var library = Self.library()
        let ids = Dictionary(uniqueKeysWithValues: library.records.map { ($0.name, $0.id) })
        for name in ["a.kdbx", "b.kdbx", "c.kdbx"] { library.pin(try #require(ids[name])) }
        library.setHidden(true, try #require(ids["a.kdbx"]))
        #expect(Self.names(library.pinned) == ["b.kdbx", "c.kdbx"])
        library.movePinned(from: IndexSet(integer: 1), to: 0)
        #expect(Self.names(library.pinned) == ["c.kdbx", "b.kdbx"])
        library.showHidden = true
        #expect(Self.names(library.pinned) == ["a.kdbx", "c.kdbx", "b.kdbx"], "a keeps the first place")
    }

    @Test("A document that loses rows on decoding is kept aside before the next save")
    func lossyDocumentKeptAside() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vault-library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = VaultLibraryStore(folder: folder)
        let damaged = store.damagedCopy.path(percentEncoded: false)
        try Data(#"{"version": 1, "records": {"not": "an array"}}"#.utf8).write(to: store.file)
        #expect(store.load() == .library(VaultLibrary()))
        #expect(FileManager.default.fileExists(atPath: damaged), "rows of the wrong shape: copy kept")
        try FileManager.default.removeItem(atPath: damaged)
        let oneBadRow = #"{"records": [{"id": "not-a-uuid", "key": "/b", "name": "b", "bookmark": "AAEC"}]}"#
        try Data(oneBadRow.utf8).write(to: store.file)
        _ = store.load()
        #expect(FileManager.default.fileExists(atPath: damaged), "a dropped row: copy kept")
        try FileManager.default.removeItem(atPath: damaged)
        try store.save(Self.library())
        _ = store.load()
        #expect(!FileManager.default.fileExists(atPath: damaged), "a clean document makes no copy")
    }

    @Test("Merging a pinned row into the row an open started from keeps the pin")
    func mergeKeepsPin() throws {
        var library = Self.library()
        let vaultA = try #require(library.records.first { $0.name == "a.kdbx" }).id
        let vaultB = try #require(library.records.first { $0.name == "b.kdbx" }).id
        library.pin(vaultB)
        let onB = VaultFile(key: "/files/b.kdbx", bookmark: Data("b2".utf8), name: "b.kdbx", location: nil, modified: nil, size: nil)
        library.recordOpen(onB, at: Self.origin, row: vaultA)
        #expect(library.records.first { $0.id == vaultA }?.pinOrder != nil)
        #expect(library.pinned.map(\.id) == [vaultA])
    }

    @Test("The backup chores (#276) are saved and read again; one that does not read is dropped, never taken for a deletion")
    func stored() throws {
        let (one, two) = (UUID(), UUID())
        let library = VaultLibrary(backupChores: [BackupChore(from: one, into: two), BackupChore(from: two, into: nil)])
        #expect(try VaultLibraryStore.decode(VaultLibraryStore.encode(library)) == library)
        for bad in [#"{"from":"\#(one)"}"#, #"{"from":"\#(one)","into":"\#(two)"}"#, #"{"action":"move","from":"\#(one)"}"#,
                    #"{"action":"move","from":"\#(one)","into":"?"}"#, #"{"action":"delete","from":"\#(one)","into":"\#(two)"}"#,
                    #"{"action":"delete"}"#, #"{"action":"wipe","from":"\#(one)"}"#] {
            let read = try VaultLibraryStore.decode(Data(#"{"version":1,"records":[],"backupChores":[\#(bad)]}"#.utf8))
            #expect(read.backupChores.isEmpty, "\(bad)")
        }
        #expect(try VaultLibraryStore.decode(Data(#"{"version":1,"records":[]}"#.utf8)).backupChores.isEmpty)
    }
}
