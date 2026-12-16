// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// Outline row ids are kind + UUID (#39, note from the review of #118): a group keeps its id, so its expanded state,
/// when rows are added or removed before it; a UUID a malformed file repeats still gives unique ids.
@Suite("Outline row ids")
struct OutlineRowIDTests {
    static func entry(_ title: String, uuid: UUID = UUID()) -> Entry {
        Entry(uuid: uuid, fields: [EntryField(key: "Title", value: .plain(title))])
    }

    @Test("A row keeps its id when rows are added before it")
    func stableWhenInserted() {
        let child = RecycleBinOutlineTests.group("Child")
        var root = RecycleBinOutlineTests.group("Root", groups: [child])
        root.entries = [Self.entry("B")]
        let before = DatabaseOutline(root).rows
        root.groups.insert(RecycleBinOutlineTests.group("Added"), at: 0)
        root.entries.insert(Self.entry("A"), at: 0)
        let after = DatabaseOutline(root).rows
        for row in before {
            #expect(after.contains { $0.id == row.id }, "\(row.id)")
        }
        #expect(before.first?.id == OutlineRowID(kind: .group, uuid: child.uuid, occurrence: 0))
    }

    @Test("Kind is part of the id; a repeated UUID gets the next occurrence, so ids stay unique")
    func repeatedUUID() {
        let shared = UUID()
        var root = RecycleBinOutlineTests.group("Root", groups: [
            RecycleBinOutlineTests.group("G1", uuid: shared), RecycleBinOutlineTests.group("G2", uuid: shared)
        ])
        root.entries = [Self.entry("E1", uuid: shared), Self.entry("E2", uuid: shared)]
        let ids = DatabaseOutline(root).rows.map(\.id)
        #expect(ids == [
            OutlineRowID(kind: .group, uuid: shared, occurrence: 0), OutlineRowID(kind: .group, uuid: shared, occurrence: 1),
            OutlineRowID(kind: .entry, uuid: shared, occurrence: 0), OutlineRowID(kind: .entry, uuid: shared, occurrence: 1)
        ])
        #expect(Set(ids).count == ids.count)
    }
}
