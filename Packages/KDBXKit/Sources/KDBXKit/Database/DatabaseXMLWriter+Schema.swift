// SPDX-License-Identifier: MPL-2.0
import Foundation

// The KeePass XML schema, element by element, in the order of its sequences (https://keepass.info/help/download/
// KDBX_XML.xsd, "KDBX 4.1 XML Schema", SHA-256 4080746b…2028, re-read 2026-12-07 for LOT-013): `TMeta`, `TRoot`,
// `TGroup`, `TEntry`, `TTimes`, `TAutoType`, `TCustomIcon`, `TCustomDataWithTimes`, `TDeletedObjects`. The writer's
// primitives (`node`, `list`, `leaf`, `text`) are in DatabaseXMLWriter.swift.
extension DatabaseXMLWriter {
    func document(_ database: Database, in parent: inout Children) throws(WriteError) {
        let unknown = database.unknown
        try node("KeePassFile", unknown: unknown, in: &parent) { (children: inout Children) throws(WriteError) in
            try meta(database.meta, in: &children)
            // `Root` (XSD `TRoot`): the root group, then `DeletedObjects`; its unknown content is on the document.
            try container("Root", path: "Root", unknown: unknown, in: &children) { (children: inout Children) throws(WriteError) in
                try group(database.root, in: &children)
                try list(database.deletedObjects, container: "Root/DeletedObjects", unknown: unknown, in: &children,
                         write: deletedObject)
            }
        }
    }

    func meta(_ meta: Meta, in parent: inout Children) throws(WriteError) {
        let unknown = meta.unknown
        try node("Meta", unknown: unknown, in: &parent) { (children: inout Children) throws(WriteError) in
            try text("Generator", meta.generator, unknown, &children, always: true)
            try leaf("SettingsChanged", Self.time(meta.settingsChanged), unknown, &children)
            try text("DatabaseName", meta.databaseName, unknown, &children, always: true)
            try leaf("DatabaseNameChanged", Self.time(meta.databaseNameChanged), unknown, &children)
            try text("DatabaseDescription", meta.databaseDescription, unknown, &children, always: true)
            try leaf("DatabaseDescriptionChanged", Self.time(meta.databaseDescriptionChanged), unknown, &children)
            try text("DefaultUserName", meta.defaultUserName, unknown, &children, always: true)
            try leaf("DefaultUserNameChanged", Self.time(meta.defaultUserNameChanged), unknown, &children)
            try leaf("MaintenanceHistoryDays", Self.number(meta.maintenanceHistoryDays), unknown, &children)
            try text("Color", meta.color, unknown, &children, always: true)
            try leaf("MasterKeyChanged", Self.time(meta.masterKeyChanged), unknown, &children)
            try leaf("MasterKeyChangeRec", Self.number(meta.masterKeyChangeRecommended), unknown, &children)
            try leaf("MasterKeyChangeForce", Self.number(meta.masterKeyChangeForced), unknown, &children)
            try leaf("MasterKeyChangeForceOnce", Self.bool(meta.masterKeyChangeForceOnce), unknown, &children)
            if let protection = meta.memoryProtection { try memoryProtection(protection, in: &children) }
            try list(meta.customIcons, container: "CustomIcons", unknown: unknown, in: &children, write: customIcon)
            try leaf("RecycleBinEnabled", Self.bool(meta.recycleBinEnabled), unknown, &children)
            try leaf("RecycleBinUUID", Self.uuid(meta.recycleBinUUID), unknown, &children)
            try leaf("RecycleBinChanged", Self.time(meta.recycleBinChanged), unknown, &children)
            try leaf("EntryTemplatesGroup", Self.uuid(meta.entryTemplatesGroup), unknown, &children)
            try leaf("EntryTemplatesGroupChanged", Self.time(meta.entryTemplatesGroupChanged), unknown, &children)
            try leaf("HistoryMaxItems", Self.number(meta.historyMaxItems), unknown, &children)
            try leaf("HistoryMaxSize", Self.number(meta.historyMaxSize), unknown, &children)
            try leaf("LastSelectedGroup", Self.uuid(meta.lastSelectedGroup), unknown, &children)
            try leaf("LastTopVisibleGroup", Self.uuid(meta.lastTopVisibleGroup), unknown, &children)
            // KDBX 3.1 pool: its binaries go to the KDBX 4 inner header; only what was unknown in it stays here.
            try list([Bool](), container: "Binaries", unknown: unknown, in: &children) { (_: Bool, _: inout Children) in }
            try customData(meta.customData, unknown: unknown, in: &children)
        }
    }

    func memoryProtection(_ protection: MemoryProtection, in parent: inout Children) throws(WriteError) {
        let unknown = protection.unknown
        try node("MemoryProtection", unknown: unknown, in: &parent) { (children: inout Children) throws(WriteError) in
            try leaf("ProtectTitle", Self.bool(protection.protectTitle), unknown, &children)
            try leaf("ProtectUserName", Self.bool(protection.protectUserName), unknown, &children)
            try leaf("ProtectPassword", Self.bool(protection.protectPassword), unknown, &children)
            try leaf("ProtectURL", Self.bool(protection.protectURL), unknown, &children)
            try leaf("ProtectNotes", Self.bool(protection.protectNotes), unknown, &children)
        }
    }

    func customIcon(_ icon: CustomIcon, in parent: inout Children) throws(WriteError) {
        let unknown = icon.unknown
        try node("Icon", unknown: unknown, in: &parent) { (children: inout Children) throws(WriteError) in
            try leaf("UUID", Self.uuid(icon.uuid), unknown, &children)
            try leaf("Data", Data(icon.data).base64EncodedString(), unknown, &children)
            try text("Name", icon.name ?? "", unknown, &children) // 4.1 item: an empty name is not written (G8)
            try leaf("LastModificationTime", Self.time(icon.lastModificationTime), unknown, &children)
        }
    }

    func customData(_ items: [CustomDataItem], unknown: UnknownXML, in parent: inout Children) throws(WriteError) {
        try list(items, container: "CustomData", unknown: unknown, in: &parent, write: customDataItem)
    }

    func customDataItem(_ item: CustomDataItem, in parent: inout Children) throws(WriteError) {
        let unknown = item.unknown
        try node("Item", unknown: unknown, in: &parent) { (children: inout Children) throws(WriteError) in
            try leaf("Key", item.key, unknown, &children)
            try leaf("Value", item.value, unknown, &children)
            try leaf("LastModificationTime", Self.time(item.lastModificationTime), unknown, &children)
        }
    }

    func times(_ times: Times?, in parent: inout Children) throws(WriteError) {
        guard let times else { return }
        let unknown = times.unknown
        try node("Times", unknown: unknown, in: &parent) { (children: inout Children) throws(WriteError) in
            try leaf("CreationTime", Self.time(times.creation), unknown, &children)
            try leaf("LastModificationTime", Self.time(times.lastModification), unknown, &children)
            try leaf("LastAccessTime", Self.time(times.lastAccess), unknown, &children)
            try leaf("ExpiryTime", Self.time(times.expiry), unknown, &children)
            try leaf("Expires", Self.bool(times.expires), unknown, &children)
            try leaf("UsageCount", Self.number(times.usageCount), unknown, &children)
            try leaf("LocationChanged", Self.time(times.locationChanged), unknown, &children)
        }
    }

    func group(_ group: Group, in parent: inout Children) throws(WriteError) {
        let unknown = group.unknown
        try node("Group", unknown: unknown, in: &parent) { (children: inout Children) throws(WriteError) in
            try leaf("UUID", Self.uuid(group.uuid), unknown, &children)
            try text("Name", group.name, unknown, &children, always: true)
            try text("Notes", group.notes, unknown, &children, always: true)
            try leaf("IconID", Self.number(group.iconID), unknown, &children)
            try leaf("CustomIconUUID", Self.uuid(group.customIconUUID), unknown, &children)
            try times(group.times, in: &children)
            try leaf("IsExpanded", Self.bool(group.isExpanded), unknown, &children)
            try text("DefaultAutoTypeSequence", group.defaultAutoTypeSequence, unknown, &children, always: true)
            try leaf("EnableAutoType", Self.inheritable(group.enableAutoType), unknown, &children)
            try leaf("EnableSearching", Self.inheritable(group.enableSearching), unknown, &children)
            try leaf("LastTopVisibleEntry", Self.uuid(group.lastTopVisibleEntry), unknown, &children)
            try leaf("PreviousParentGroup", Self.uuid(group.previousParentGroup), unknown, &children)
            try text("Tags", group.tags, unknown, &children)
            try customData(group.customData, unknown: unknown, in: &children)
            for entry in group.entries { try self.entry(entry, in: &children) }
            for child in group.groups { try self.group(child, in: &children) }
        }
    }

    func entry(_ entry: Entry, in parent: inout Children) throws(WriteError) {
        let unknown = entry.unknown
        try node("Entry", unknown: unknown, in: &parent) { (children: inout Children) throws(WriteError) in
            try leaf("UUID", Self.uuid(entry.uuid), unknown, &children)
            try leaf("IconID", Self.number(entry.iconID), unknown, &children)
            try leaf("CustomIconUUID", Self.uuid(entry.customIconUUID), unknown, &children)
            try text("ForegroundColor", entry.foregroundColor, unknown, &children, always: true)
            try text("BackgroundColor", entry.backgroundColor, unknown, &children, always: true)
            try text("OverrideURL", entry.overrideURL, unknown, &children, always: true)
            try leaf("QualityCheck", Self.bool(entry.qualityCheck), unknown, &children)
            try text("Tags", entry.tags, unknown, &children, always: true)
            try leaf("PreviousParentGroup", Self.uuid(entry.previousParentGroup), unknown, &children)
            try times(entry.times, in: &children)
            for field in entry.fields { try self.field(field, in: &children) }
            for binary in entry.binaries { try self.binary(binary, in: &children) }
            if let autoType = entry.autoType { try self.autoType(autoType, in: &children) }
            try customData(entry.customData, unknown: unknown, in: &children)
            try list(entry.history, container: "History", unknown: unknown, in: &children, write: self.entry)
        }
    }

    func field(_ field: EntryField, in parent: inout Children) throws(WriteError) {
        let unknown = field.unknown
        try node("String", unknown: unknown, in: &parent) { (children: inout Children) throws(WriteError) in
            try leaf("Key", field.key, unknown, &children)
            var attributes = Self.attributes(unknown, of: "Value")
            switch field.value {
            case .plain(let text):
                try element("Value", attributes: attributes, content: .text(text), in: &children)
            case .protected(let secret):
                attributes.insert(UnknownXMLAttribute(element: "Value", name: "Protected", value: "True"), at: 0)
                try element("Value", attributes: attributes, content: .protected(secret.bytes), in: &children)
            }
        }
    }

    func binary(_ binary: EntryBinary, in parent: inout Children) throws(WriteError) {
        let unknown = binary.unknown
        try node("Binary", unknown: unknown, in: &parent) { (children: inout Children) throws(WriteError) in
            try leaf("Key", binary.key, unknown, &children)
            let attributes = [UnknownXMLAttribute(element: "Value", name: "Ref", value: String(binary.ref))]
                + Self.attributes(unknown, of: "Value")
            try element("Value", attributes: attributes, content: .text(""), in: &children)
        }
    }

    func autoType(_ autoType: AutoType, in parent: inout Children) throws(WriteError) {
        let unknown = autoType.unknown
        try node("AutoType", unknown: unknown, in: &parent) { (children: inout Children) throws(WriteError) in
            try leaf("Enabled", Self.bool(autoType.enabled), unknown, &children)
            try leaf("DataTransferObfuscation", Self.number(autoType.dataTransferObfuscation), unknown, &children)
            try text("DefaultSequence", autoType.defaultSequence, unknown, &children)
            for association in autoType.associations {
                let unknown = association.unknown
                try node("Association", unknown: unknown, in: &children) { (children: inout Children) throws(WriteError) in
                    // Both required by the XSD: written even when empty.
                    try leaf("Window", association.window, unknown, &children)
                    try leaf("KeystrokeSequence", association.keystrokeSequence, unknown, &children)
                }
            }
        }
    }

    func deletedObject(_ object: DeletedObject, in parent: inout Children) throws(WriteError) {
        let unknown = object.unknown
        try node("DeletedObject", unknown: unknown, in: &parent) { (children: inout Children) throws(WriteError) in
            try leaf("UUID", Self.uuid(object.uuid), unknown, &children)
            try leaf("DeletionTime", Self.time(object.deletionTime), unknown, &children)
        }
    }
}
