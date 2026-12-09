// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// #113 (owner feedback F3): the recycle bin, the group `Meta.RecycleBinUUID` names, is listed last, apart from the
/// other groups, which keep their document order.
@Suite("Recycle bin in the outline", .timeLimit(.minutes(1)))
struct RecycleBinOutlineTests {
    static func open() throws -> DatabaseOutline {
        let folder = "keepassxc-2.7.10/"
        let data = try DatabaseOpenerTests.fixture(folder + "kdbx-recyclebin.kdbx")
        let key = try KeyFile(contentsOf: DatabaseOpenerTests.fixtures.appending(path: folder + "kdbx-recyclebin.keyx"))
        return try DatabaseOpener.open(data, password: "", keyFile: key, options: DatabaseOpener.options())
    }

    @Test("KeePassXC 2.7.10 file: groups Zeta, Alpha, Omega in document order; the bin 'Corbeille' apart, with its entry")
    func binApart() throws {
        // keepassxc-2.7.10/MANIFEST.md: document order Zeta, Alpha, Corbeille, Omega; RecycleBinUUID = Corbeille.
        let outline = try Self.open()
        #expect(outline.groups.map(\.name) == ["Zeta", "Alpha", "Omega"])
        #expect(outline.recycleBin?.name == "Corbeille")
        #expect(outline.recycleBin?.entries.map(\.title) == ["Old login"])
        #expect(outline.entries.map(\.title) == ["Kept"])
        #expect(outline.groups.allSatisfy { $0.recycleBin == nil }, "only the root holds the bin")
    }

    @Test("The listing without the bin keeps everything else in order, for the bin's own section (#129)")
    func rowsWithoutBin() throws {
        let outline = try Self.open()
        #expect(Self.labels(outline.rowsWithoutRecycleBin) == ["group:Zeta", "group:Alpha", "group:Omega", "entry:Kept"])
        #expect(outline.recycleBin?.name == "Corbeille")
    }

    @Test("Display order: the groups, then the entries, then the bin, whatever the order in the file")
    func rowsOrder() throws {
        let rows = try Self.open().rows
        let labels = rows.map { row -> String in
            switch row.kind {
            case .group(let group): "group:\(group.name)"
            case .entry(let entry): "entry:\(entry.title)"
            case .recycleBin(let bin): "bin:\(bin.name)"
            }
        }
        #expect(labels == ["group:Zeta", "group:Alpha", "group:Omega", "entry:Kept", "bin:Corbeille"])
    }

    static func labels(_ rows: [OutlineRow]) -> [String] {
        rows.map { row in
            switch row.kind {
            case .group(let group): "group:\(group.name)"
            case .entry(let entry): "entry:\(entry.title)"
            case .recycleBin(let bin): "bin:\(bin.name)"
            }
        }
    }

    static func group(_ name: String, uuid: UUID = UUID(), groups: [Group] = []) -> Group {
        var group = Group(uuid: uuid)
        group.name = name
        group.groups = groups
        return group
    }

    @Test("A bin inside a subgroup is listed last inside that subgroup")
    func nestedBin() {
        let binID = UUID()
        let parent = Self.group("Parent", groups: [Self.group("Bin", uuid: binID), Self.group("Child")])
        let outline = DatabaseOutline(Self.group("Root", groups: [parent]), recycleBin: binID)
        #expect(Self.labels(outline.rows) == ["group:Parent"])
        #expect(Self.labels(outline.groups[0].rows) == ["group:Child", "bin:Bin"])
    }

    @Test("Two groups with the bin's UUID: the first is the bin, the second stays listed; row ids stay unique")
    func duplicateBinUUID() {
        let binID = UUID()
        let root = Self.group("Root", groups: [Self.group("First", uuid: binID), Self.group("X"), Self.group("Second", uuid: binID)])
        let rows = DatabaseOutline(root, recycleBin: binID).rows
        #expect(Self.labels(rows) == ["group:X", "group:Second", "bin:First"])
        #expect(Set(rows.map(\.id)).count == rows.count)
    }

    @Test("Which group is the bin: Meta.RecycleBinUUID unless disabled; none when unset (zero UUID) or absent")
    func binRule() {
        let uuid = UUID()
        let zero = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
        #expect(DatabaseOutline.recycleBinID(enabled: true, uuid: uuid) == uuid)
        #expect(DatabaseOutline.recycleBinID(enabled: false, uuid: uuid) == nil)
        #expect(DatabaseOutline.recycleBinID(enabled: true, uuid: zero) == nil)
        #expect(DatabaseOutline.recycleBinID(enabled: true, uuid: nil) == nil)
        var meta = Meta()
        meta.recycleBinUUID = uuid
        #expect(DatabaseOutline.recycleBinID(meta) == uuid, "RecycleBinEnabled absent: enabled")
        meta.recycleBinEnabled = false
        #expect(DatabaseOutline.recycleBinID(meta) == nil)
    }
}
