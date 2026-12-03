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
        let a = try #require(library.records.first { $0.name == "a.kdbx" }).id
        let c = try #require(library.records.first { $0.name == "c.kdbx" }).id
        library.pin(a)
        library.pin(c)
        #expect(Self.names(library.pinned) == ["a.kdbx", "c.kdbx"])
        #expect(Self.names(library.others) == ["b.kdbx"])
        library.sort = .name
        #expect(Self.names(library.pinned) == ["a.kdbx", "c.kdbx"])
        library.movePinned(from: IndexSet(integer: 1), to: 0)
        #expect(Self.names(library.pinned) == ["c.kdbx", "a.kdbx"])
        library.unpin(c)
        #expect(Self.names(library.pinned) == ["a.kdbx"])
        #expect(Set(Self.names(library.others)) == ["b.kdbx", "c.kdbx"])
        library.pin(a)
        #expect(library.pinned.count == 1, "pinning twice keeps one entry")
    }

    @Test("Hidden vaults leave both sections unless 'show hidden' is on; remove deletes the row")
    func hideAndRemove() throws {
        var library = Self.library()
        let b = try #require(library.records.first { $0.name == "b.kdbx" }).id
        let a = try #require(library.records.first { $0.name == "a.kdbx" }).id
        library.pin(a)
        library.setHidden(true, b)
        library.setHidden(true, a)
        #expect(library.pinned.isEmpty)
        #expect(Self.names(library.others) == ["c.kdbx"])
        library.showHidden = true
        #expect(Self.names(library.pinned) == ["a.kdbx"])
        #expect(Self.names(library.others).contains("b.kdbx"))
        library.remove(b)
        #expect(!library.records.contains { $0.id == b })
        #expect(library.records.count == 2)
    }

    @Test("Round trip through the store keeps every field")
    func roundTrip() throws {
        var library = Self.library()
        let a = try #require(library.records.first { $0.name == "a.kdbx" }).id
        library.pin(a)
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
        #expect(store.load() == VaultLibrary())
        let library = Self.library()
        try store.save(library)
        #expect(store.load() == library)
        try Data("not json".utf8).write(to: store.file)
        #expect(store.load() == VaultLibrary())
        #expect(FileManager.default.fileExists(atPath: store.damagedCopy.path(percentEncoded: false)))
    }

    @Test("No secret in the persisted form: only names, places, dates, sizes and bookmarks")
    func noSecret() throws {
        let json = try #require(String(data: VaultLibraryStore.encode(Self.library()), encoding: .utf8))
        for word in ["password", "key file", "keyFile", "secret"] {
            #expect(!json.localizedCaseInsensitiveContains(word), "\(word)")
        }
    }
}
