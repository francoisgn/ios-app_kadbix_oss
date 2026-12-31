// SPDX-License-Identifier: MPL-2.0
import Foundation

// One builder per modelled element of the XML schema (https://keepass.info/help/download/KDBX_XML.xsd). Children are
// accepted in any order: the XSD comments say `TGroup`, `TEntry` and `TAutoType` are "actually unordered" except for
// the lists, and pykeepass writes `Tags` and `String` after `AutoType` (LOT-010 fixtures).

/// The zero UUID, a placeholder until the required `UUID` child is read.
let zeroUUID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

/// `KeePassFile`: `Meta`, then `Root` with its `Group` and `DeletedObjects` (XSD `TRoot`).
final class DocumentBuilder: ModelBuilder<DatabaseXMLReader.Document> {
    init() {
        super.init(DatabaseXMLReader.Document(root: Group(uuid: zeroUUID)), leaves: [:], required: ["Root", "Root/Group"])
    }

    override func child(_ name: String, in container: String, reader: DatabaseXMLReader) throws(KDBXError) -> XMLChildKind {
        switch (container, name) {
        case ("", "Meta"):
            try markSeen(name, reader: reader)
            return .node(MetaBuilder())
        case ("", "Root"), ("Root", "DeletedObjects"):
            let list = container.isEmpty ? name : "\(container)/\(name)"
            try markSeen(list, reader: reader, at: name)
            return .list(list)
        case ("Root", "Group"):
            try markSeen("Root/Group", reader: reader, at: name)
            return .node(GroupBuilder())
        case ("Root/DeletedObjects", "DeletedObject"):
            return .node(ModelBuilder(DeletedObject(uuid: zeroUUID), leaves: XMLSchema.deletedObject, required: ["UUID"]))
        default:
            return .leaf
        }
    }

    override func attach(_ child: any XMLNodeBuilder, in container: String, reader: DatabaseXMLReader) throws(KDBXError) {
        if let meta = child as? MetaBuilder {
            model.meta = meta.model
        } else if let group = child as? GroupBuilder {
            model.root = group.model
        } else if let deleted = child as? ModelBuilder<DeletedObject> {
            model.deletedObjects.append(deleted.model)
        }
    }
}

/// `Meta` (XSD `TMeta`); its `Binaries` pool is read only for KDBX 3.1 and plain XML (in KDBX 4 it is unknown content).
final class MetaBuilder: ModelBuilder<Meta> {
    init() {
        super.init(Meta(), leaves: XMLSchema.meta)
    }

    override func child(_ name: String, in container: String, reader: DatabaseXMLReader) throws(KDBXError) -> XMLChildKind {
        switch (container, name) {
        case ("", "MemoryProtection"):
            try markSeen(name, reader: reader)
            return .node(ModelBuilder(MemoryProtection(), leaves: XMLSchema.memoryProtection))
        case ("", "CustomIcons"), ("", "CustomData"):
            try markSeen(name, reader: reader)
            return .list(name)
        case ("", "Binaries") where reader.configuration.readsBinaryPool:
            try markSeen(name, reader: reader)
            return .list(name)
        case ("CustomIcons", "Icon"):
            return .node(ModelBuilder(CustomIcon(uuid: zeroUUID, data: []), leaves: XMLSchema.customIcon, required: ["UUID", "Data"]))
        case ("CustomData", "Item"):
            return .node(XMLSchema.customDataItemBuilder())
        default:
            return .leaf
        }
    }

    override func take(_ leaf: XMLLeaf, in container: String, reader: DatabaseXMLReader) throws(KDBXError) -> Bool {
        if container == "Binaries", leaf.name == "Binary" {
            let id = try reader.addPoolBinary(leaf)
            // Like every other element's: kept for the writer, under the binary's ID.
            keep(attributes: leaf.attributes, of: "Binaries/Binary#" + String(id), known: ["ID", "Compressed", "Protected"],
                 reader: reader)
            return true
        }
        return try super.take(leaf, in: container, reader: reader)
    }

    override func attach(_ child: any XMLNodeBuilder, in container: String, reader: DatabaseXMLReader) throws(KDBXError) {
        if let protection = child as? ModelBuilder<MemoryProtection> {
            model.memoryProtection = protection.model
        } else if let icon = child as? ModelBuilder<CustomIcon> {
            model.customIcons.append(icon.model)
        } else if let item = child as? ModelBuilder<CustomDataItem> {
            model.customData.append(item.model)
        }
    }

    /// KDBX 3.1: `HeaderHash`, when present, equals the SHA-256 of the outer header, compared in constant time
    /// (XSD annotation of `HeaderHash`, kdbx_4.html, lesson K8). Absent: accepted (KDBX-NOTES G1). KDBX 4: not checked.
    override func finish(reader: DatabaseXMLReader) throws(KDBXError) {
        try super.finish(reader: reader)
        guard let expected = reader.configuration.expectedHeaderHash, let stored = model.headerHash else { return }
        guard PlatformCrypto.constantTimeEqual(stored, expected) else { throw .headerHashMismatch }
    }
}

/// `Group` (XSD `TGroup`).
final class GroupBuilder: ModelBuilder<Group> {
    init() {
        super.init(Group(uuid: zeroUUID), leaves: XMLSchema.group, required: ["UUID"])
    }

    override func child(_ name: String, in container: String, reader: DatabaseXMLReader) throws(KDBXError) -> XMLChildKind {
        switch (container, name) {
        case ("", "Times"):
            try markSeen(name, reader: reader)
            return .node(XMLSchema.timesBuilder())
        case ("", "CustomData"):
            try markSeen(name, reader: reader)
            return .list(name)
        case ("", "Entry"):
            return .node(EntryBuilder())
        case ("", "Group"):
            return .node(GroupBuilder())
        case ("CustomData", "Item"):
            return .node(XMLSchema.customDataItemBuilder())
        default:
            return .leaf
        }
    }

    override func attach(_ child: any XMLNodeBuilder, in container: String, reader: DatabaseXMLReader) throws(KDBXError) {
        if let entry = child as? EntryBuilder {
            model.entries.append(entry.model)
        } else if let group = child as? GroupBuilder {
            model.groups.append(group.model)
        } else if let times = child as? ModelBuilder<Times> {
            model.times = times.model
        } else if let item = child as? ModelBuilder<CustomDataItem> {
            model.customData.append(item.model)
        }
    }
}

/// `Entry` (XSD `TEntry`), also inside `History`.
final class EntryBuilder: ModelBuilder<Entry> {
    init() {
        super.init(Entry(uuid: zeroUUID), leaves: XMLSchema.entry, required: ["UUID"])
    }

    override func child(_ name: String, in container: String, reader: DatabaseXMLReader) throws(KDBXError) -> XMLChildKind {
        switch (container, name) {
        case ("", "Times"):
            try markSeen(name, reader: reader)
            return .node(XMLSchema.timesBuilder())
        case ("", "AutoType"):
            try markSeen(name, reader: reader)
            return .node(AutoTypeBuilder())
        case ("", "CustomData"), ("", "History"):
            try markSeen(name, reader: reader)
            return .list(name)
        case ("", "String"):
            return .node(FieldBuilder())
        case ("", "Binary"):
            return .node(BinaryReferenceBuilder())
        case ("CustomData", "Item"):
            return .node(XMLSchema.customDataItemBuilder())
        case ("History", "Entry"):
            return .node(EntryBuilder())
        default:
            return .leaf
        }
    }

    override func attach(_ child: any XMLNodeBuilder, in container: String, reader: DatabaseXMLReader) throws(KDBXError) {
        if let field = child as? FieldBuilder {
            model.fields.append(field.model)
        } else if let binary = child as? BinaryReferenceBuilder {
            model.binaries.append(binary.model)
        } else if let item = child as? EntryBuilder {
            model.history.append(item.model)
        } else if let times = child as? ModelBuilder<Times> {
            model.times = times.model
        } else if let autoType = child as? AutoTypeBuilder {
            model.autoType = autoType.model
        } else if let item = child as? ModelBuilder<CustomDataItem> {
            model.customData.append(item.model)
        }
    }
}

/// `Entry/String` (XSD `TProtectedString`): `Key`, and `Value` with `Protected` (KDBX) or `ProtectInMemory` (plain
/// XML). A protected value is unmasked here, at its end tag, in document order (lesson K5).
final class FieldBuilder: ModelBuilder<EntryField> {
    private static let valueAttributes: Set<String> = ["Protected", "ProtectInMemory"]

    init() {
        super.init(EntryField(key: "", value: .plain("")), leaves: ["Key": .text(\.key)], required: ["Key"])
    }

    override func take(_ leaf: XMLLeaf, in container: String, reader: DatabaseXMLReader) throws(KDBXError) -> Bool {
        guard container.isEmpty, leaf.name == "Value" else { return try super.take(leaf, in: container, reader: reader) }
        try markSeen(leaf.name, reader: reader)
        if leaf.isProtected {
            model.value = .protected(try reader.unprotect(leaf.text, path: reader.path(leaf.name)))
        } else if leaf.attributes["ProtectInMemory"].map({ (try? XMLValue.bool($0)) == true }) ?? false {
            model.value = .protected(SecretBytes(Array(leaf.text.utf8)))
        } else {
            model.value = .plain(leaf.text)
        }
        keep(attributes: leaf.attributes, of: leaf.name, known: Self.valueAttributes, reader: reader)
        return true
    }
}

/// `Entry/Binary` (XSD `TProtectedBinary`): `Key`, and `Value` whose `Ref` attribute indexes the pool.
final class BinaryReferenceBuilder: ModelBuilder<EntryBinary> {
    init() {
        super.init(EntryBinary(key: "", ref: 0), leaves: ["Key": .text(\.key)], required: ["Key", "Value"])
    }

    override func take(_ leaf: XMLLeaf, in container: String, reader: DatabaseXMLReader) throws(KDBXError) -> Bool {
        guard container.isEmpty, leaf.name == "Value", !leaf.isProtected else {
            return try super.take(leaf, in: container, reader: reader)
        }
        try markSeen(leaf.name, reader: reader)
        // KDBX files always refer to the pool; inline content (plain XML only, XSD) is not supported: refused, not lost.
        guard XMLText.isBlank(leaf.text), let text = leaf.attributes["Ref"],
              let ref = try? XMLValue.integer(text, minimum: 0) as Int? else {
            throw .xml(.invalidValue(path: reader.path(leaf.name)))
        }
        model.ref = ref
        keep(attributes: leaf.attributes, of: leaf.name, known: ["Ref"], reader: reader)
        return true
    }
}

/// `Entry/AutoType` (XSD `TAutoType`).
final class AutoTypeBuilder: ModelBuilder<AutoType> {
    init() {
        super.init(AutoType(), leaves: XMLSchema.autoType)
    }

    override func child(_ name: String, in container: String, reader: DatabaseXMLReader) throws(KDBXError) -> XMLChildKind {
        guard container.isEmpty, name == "Association" else { return .leaf }
        return .node(ModelBuilder(AutoTypeAssociation(), leaves: XMLSchema.association))
    }

    override func attach(_ child: any XMLNodeBuilder, in container: String, reader: DatabaseXMLReader) throws(KDBXError) {
        if let association = child as? ModelBuilder<AutoTypeAssociation> {
            model.associations.append(association.model)
        }
    }
}

/// The leaf elements of each schema type, with how each one sets its field.
enum XMLSchema {
    /// `Times` of a group or an entry.
    static func timesBuilder() -> ModelBuilder<Times> {
        ModelBuilder(Times(), leaves: times)
    }

    /// A `CustomData/Item` of Meta, a group or an entry.
    static func customDataItemBuilder() -> ModelBuilder<CustomDataItem> {
        ModelBuilder(CustomDataItem(key: "", value: ""), leaves: customDataItem, required: ["Key"])
    }

    static let meta: [String: LeafSetter<Meta>] = [
        "Generator": .text(\.generator), "HeaderHash": .optionalBytes(\.headerHash),
        "SettingsChanged": .timestamp(\.settingsChanged),
        "DatabaseName": .text(\.databaseName), "DatabaseNameChanged": .timestamp(\.databaseNameChanged),
        "DatabaseDescription": .text(\.databaseDescription),
        "DatabaseDescriptionChanged": .timestamp(\.databaseDescriptionChanged),
        "DefaultUserName": .text(\.defaultUserName), "DefaultUserNameChanged": .timestamp(\.defaultUserNameChanged),
        "MaintenanceHistoryDays": .integer(\.maintenanceHistoryDays), "Color": .text(\.color),
        "MasterKeyChanged": .timestamp(\.masterKeyChanged),
        "MasterKeyChangeRec": .integer(\.masterKeyChangeRecommended, minimum: -1),
        "MasterKeyChangeForce": .integer(\.masterKeyChangeForced, minimum: -1),
        "MasterKeyChangeForceOnce": .bool(\.masterKeyChangeForceOnce),
        "RecycleBinEnabled": .bool(\.recycleBinEnabled), "RecycleBinUUID": .uuid(\.recycleBinUUID),
        "RecycleBinChanged": .timestamp(\.recycleBinChanged),
        "EntryTemplatesGroup": .uuid(\.entryTemplatesGroup),
        "EntryTemplatesGroupChanged": .timestamp(\.entryTemplatesGroupChanged),
        "HistoryMaxItems": .integer(\.historyMaxItems, minimum: -1),
        "HistoryMaxSize": .integer(\.historyMaxSize, minimum: -1),
        "LastSelectedGroup": .uuid(\.lastSelectedGroup), "LastTopVisibleGroup": .uuid(\.lastTopVisibleGroup)
    ]

    static let memoryProtection: [String: LeafSetter<MemoryProtection>] = [
        "ProtectTitle": .bool(\.protectTitle), "ProtectUserName": .bool(\.protectUserName),
        "ProtectPassword": .bool(\.protectPassword), "ProtectURL": .bool(\.protectURL), "ProtectNotes": .bool(\.protectNotes)
    ]

    static let customIcon: [String: LeafSetter<CustomIcon>] = [
        "UUID": .requiredUUID(\.uuid), "Data": .bytes(\.data), "Name": .optionalText(\.name),
        "LastModificationTime": .timestamp(\.lastModificationTime)
    ]

    static let customDataItem: [String: LeafSetter<CustomDataItem>] = [
        "Key": .text(\.key), "Value": .text(\.value), "LastModificationTime": .timestamp(\.lastModificationTime)
    ]

    static let times: [String: LeafSetter<Times>] = [
        "CreationTime": .timestamp(\.creation), "LastModificationTime": .timestamp(\.lastModification),
        "LastAccessTime": .timestamp(\.lastAccess), "ExpiryTime": .timestamp(\.expiry), "Expires": .bool(\.expires),
        "UsageCount": .integer(\.usageCount), "LocationChanged": .timestamp(\.locationChanged)
    ]

    static let group: [String: LeafSetter<Group>] = [
        "UUID": .requiredUUID(\.uuid), "Name": .text(\.name), "Notes": .text(\.notes),
        "IconID": .integer(\.iconID, minimum: 0), "CustomIconUUID": .uuid(\.customIconUUID),
        "IsExpanded": .bool(\.isExpanded), "DefaultAutoTypeSequence": .text(\.defaultAutoTypeSequence),
        "EnableAutoType": .inheritable(\.enableAutoType), "EnableSearching": .inheritable(\.enableSearching),
        "LastTopVisibleEntry": .uuid(\.lastTopVisibleEntry), "PreviousParentGroup": .uuid(\.previousParentGroup),
        "Tags": .text(\.tags)
    ]

    static let entry: [String: LeafSetter<Entry>] = [
        "UUID": .requiredUUID(\.uuid), "IconID": .integer(\.iconID, minimum: 0), "CustomIconUUID": .uuid(\.customIconUUID),
        "ForegroundColor": .text(\.foregroundColor), "BackgroundColor": .text(\.backgroundColor),
        "OverrideURL": .text(\.overrideURL), "QualityCheck": .bool(\.qualityCheck), "Tags": .text(\.tags),
        "PreviousParentGroup": .uuid(\.previousParentGroup)
    ]

    static let autoType: [String: LeafSetter<AutoType>] = [
        "Enabled": .bool(\.enabled), "DataTransferObfuscation": .integer(\.dataTransferObfuscation),
        "DefaultSequence": .text(\.defaultSequence)
    ]

    static let association: [String: LeafSetter<AutoTypeAssociation>] = [
        "Window": .text(\.window), "KeystrokeSequence": .text(\.keystrokeSequence)
    ]

    static let deletedObject: [String: LeafSetter<DeletedObject>] = [
        "UUID": .requiredUUID(\.uuid), "DeletionTime": .timestamp(\.deletionTime)
    ]
}
