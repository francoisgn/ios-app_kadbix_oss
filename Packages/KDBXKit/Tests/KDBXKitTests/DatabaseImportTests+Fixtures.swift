// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit

/// The source and target databases of the import tests.
extension DatabaseImportTests {
    /// Source root ─┬─ entry "top" (every family, attachments 0 and 1, icon `ownIcon`, history with attachment 1)
    ///              ├─ A ─┬─ entry "inA" (attachment 0, shared with "top"; icon `sharedIcon`)
    ///              │     └─ Sub ─ entry "inSub"
    ///              └─ Bin (recycle bin) ─ entry "binned"
    struct Source {
        var database: Database
        let top: UUID, inA: UUID, inSub: UUID, binned: UUID, groupA: UUID, sub: UUID, bin: UUID
        let ownIcon: UUID, sharedIcon: UUID
    }

    static func source(sharedIcon: UUID = UUID()) throws -> Source {
        let ids = (0..<8).map { _ in UUID() }
        let ownIcon = UUID()
        var meta = Meta()
        meta.customIcons = [CustomIcon(uuid: ownIcon, data: [9, 9, 9]), CustomIcon(uuid: sharedIcon, data: [7, 7])]
        meta.recycleBinUUID = ids[6]
        var top = DatabaseEditTests.entry("top", uuid: ids[0])
        top.fields.append(EntryField(key: "URL", value: .plain("https://example.invalid")))
        top.binaries = [EntryBinary(key: "a.txt", ref: 0), EntryBinary(key: "b.bin", ref: 1)]
        top.customIconUUID = ownIcon
        top.iconID = 12
        top.tags = "x;y"
        top.times = Times(creation: DatabaseEditTests.earlier, lastModification: DatabaseEditTests.earlier,
                          lastAccess: DatabaseEditTests.earlier, expiry: DatabaseEditTests.later, expires: false, usageCount: 3,
                          locationChanged: DatabaseEditTests.earlier)
        top.autoType = AutoType(enabled: true, dataTransferObfuscation: 0, defaultSequence: "{USERNAME}{TAB}{PASSWORD}",
                                associations: [AutoTypeAssociation(window: "Window", keystrokeSequence: "{PASSWORD}")])
        top.customData = [CustomDataItem(key: "plugin.a", value: "1"), CustomDataItem(key: "plugin.b", value: "2")]
        top.foregroundColor = "#FF0000"
        var old = DatabaseEditTests.entry("top, old", uuid: ids[0])
        old.binaries = [EntryBinary(key: "b.bin", ref: 1)]
        old.times = Times(creation: DatabaseEditTests.earlier, lastModification: DatabaseEditTests.earlier)
        top.history = [old]
        var inA = DatabaseEditTests.entry("inA", uuid: ids[1])
        inA.binaries = [EntryBinary(key: "shared.txt", ref: 0)]
        inA.customIconUUID = sharedIcon
        var sub = Group(uuid: ids[5], name: "Sub")
        sub.entries = [DatabaseEditTests.entry("inSub", uuid: ids[2])]
        var groupA = Group(uuid: ids[4], name: "A")
        groupA.entries = [inA]
        groupA.groups = [sub]
        var bin = Group(uuid: ids[6], name: "Bin")
        bin.entries = [DatabaseEditTests.entry("binned", uuid: ids[3])]
        var root = Group(uuid: ids[7], name: "Source root")
        root.entries = [top]
        root.groups = [groupA, bin]
        let database = Database(
            formatVersion: .init(major: 4, minor: 0), meta: meta, root: root,
            deletedObjects: [DeletedObject(uuid: UUID(), deletionTime: now)],
            binaries: [InnerBinary(flags: 0, content: [1, 2, 3]), InnerBinary(flags: InnerBinary.protectFlag, content: [4, 5])],
            unknown: UnknownXML(), saveSettings: try KDBXSaveTests.settings())
        return Source(database: database, top: ids[0], inA: ids[1], inSub: ids[2], binned: ids[3], groupA: ids[4], sub: ids[5],
                      bin: ids[6], ownIcon: ownIcon, sharedIcon: sharedIcon)
    }

    /// The target: `DatabaseEditTests.tree()` (Root ─ A ─ B), a pool holding [1, 2, 3], save settings.
    static func target() throws -> DatabaseEditTests.Tree {
        var tree = DatabaseEditTests.tree()
        tree.database.binaries = [InnerBinary(flags: 0, content: [1, 2, 3])]
        tree.database.saveSettings = try KDBXSaveTests.settings()
        return tree
    }

    static func titles(_ group: Group?) -> [String] {
        (group?.entries ?? []).map { $0.field("Title")?.value.text ?? "" }
    }

    static func child(_ group: Group?, _ name: String) -> Group? {
        group?.groups.first { $0.name == name }
    }
}
