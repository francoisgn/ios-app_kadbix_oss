#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""A KeePass XML export as flat records (path -> value), the neutral form of the round-trip gate (LOT-015).

The same records as `RoundTripRecords.swift`, made without KDBXKit: Python's own XML parser on what KeePassXC
(`keepassxc-cli export`) or KeePass (its plain XML export) says a file holds. Element names: KDBX_XML.xsd,
https://keepass.info/help/download/KDBX_XML.xsd.
"""
import base64
import datetime
import gzip
import hashlib
import struct
import xml.etree.ElementTree as ElementTree

TIMES = {"CreationTime", "LastModificationTime", "LastAccessTime", "ExpiryTime", "LocationChanged", "SettingsChanged",
         "DatabaseNameChanged", "DatabaseDescriptionChanged", "DefaultUserNameChanged", "MasterKeyChanged",
         "RecycleBinChanged", "EntryTemplatesGroupChanged", "DeletionTime"}
UUIDS = {"UUID", "CustomIconUUID", "RecycleBinUUID", "EntryTemplatesGroup", "LastSelectedGroup", "LastTopVisibleGroup",
         "LastTopVisibleEntry", "PreviousParentGroup"}
BOOLS = {"Expires", "IsExpanded", "EnableAutoType", "EnableSearching", "QualityCheck", "RecycleBinEnabled",
         "ProtectTitle", "ProtectUserName", "ProtectPassword", "ProtectURL", "ProtectNotes", "MasterKeyChangeForceOnce"}
TEXTS = {"Generator", "DatabaseName", "DatabaseDescription", "DefaultUserName", "MaintenanceHistoryDays", "Color",
         "MasterKeyChangeRec", "MasterKeyChangeForce", "HistoryMaxItems", "HistoryMaxSize", "Name", "Notes", "IconID",
         "DefaultAutoTypeSequence", "ForegroundColor", "BackgroundColor", "OverrideURL", "UsageCount"}


def digest(data):
    return f"{len(data)}:{hashlib.sha256(data).hexdigest()}"


def hex_uuid(text):
    return base64.b64decode(text or "").hex().upper()


def escaped(key):
    """A key as a part of a path: anything but printable ASCII as \\u{...}, as `RoundTripRecords.escaped` writes it."""
    return "".join(c if " " <= c <= "~" else f"\\u{{{ord(c):x}}}" for c in key)


def seconds(text):
    """A time as seconds since 0001-01-01: Base64 of an Int64 (KDBX 4) or ISO 8601 text (plain XML of KeePass)."""
    if not text:
        return ""
    if "-" in text and ":" in text:
        moment = datetime.datetime.strptime(text, "%Y-%m-%dT%H:%M:%SZ")
        return str(int((moment - datetime.datetime(1, 1, 1)).total_seconds()))
    return str(struct.unpack("<q", base64.b64decode(text))[0])


def convert(name, text):
    if name in TIMES:
        return seconds(text)
    if name in UUIDS:
        return hex_uuid(text)
    return text.lower() if name in BOOLS else text


def pool(xml):
    """`Meta/Binaries` of KeePass's plain XML export: ID -> bytes (XSD `TBinaries`)."""
    contents = {}
    for item in ElementTree.fromstring(xml).findall("Meta/Binaries/Binary"):
        data = base64.b64decode(item.text or "")
        contents[item.get("ID")] = gzip.decompress(data) if (item.get("Compressed") or "").lower() == "true" else data
    return contents


class Records:
    """`binary(value, path, name)` gives the bytes of an attachment (its `Value` element, the record path of its entry,
    its name), or None when the app's tools cannot say."""

    def __init__(self, xml, binary):
        self.records = {}
        self.binary = binary
        document = ElementTree.fromstring(xml)
        self.meta(document.find("Meta"))
        self.group(document.find("Root/Group"))
        for index, item in enumerate(document.findall("Root/DeletedObjects/DeletedObject")):
            self.put(f"deleted/{index}", hex_uuid(item.findtext("UUID")) + "@" + seconds(item.findtext("DeletionTime")))

    def put(self, path, value):
        if value:
            self.records[path] = value

    def order(self, path, name, keys):
        self.put(f"{path}/order/{name}", " | ".join(escaped(key or "") for key in keys))

    def leaf(self, path, element):
        name = element.tag
        if name in TIMES | UUIDS | BOOLS | TEXTS:
            self.put(f"{path}/{name}", convert(name, element.text or ""))
        elif name == "Tags":
            self.put(f"{path}/Tags", ";".join(sorted(tag.strip() for tag in (element.text or "").replace(",", ";").split(";")
                                                     if tag.strip())))
        elif name == "CustomData":
            for item in element.findall("Item"):
                key = escaped(item.findtext("Key") or "")
                self.records[f"{path}/CustomData/{key}"] = item.findtext("Value") or ""
                self.put(f"{path}/CustomDataTime/{key}", seconds(item.findtext("LastModificationTime")))
            self.order(path, "CustomData", [item.findtext("Key") for item in element.findall("Item")])
        else:
            self.records[f"{path}/unknown/{name}"] = ElementTree.tostring(element, encoding="unicode").strip()

    def meta(self, meta):
        for element in meta:
            if element.tag == "MemoryProtection":
                for child in element:
                    self.leaf("meta", child)
            elif element.tag == "CustomIcons":
                for icon in element.findall("Icon"):
                    path = "icon/" + hex_uuid(icon.findtext("UUID"))
                    self.put(f"{path}/Data", digest(base64.b64decode(icon.findtext("Data") or "")))
                    self.put(f"{path}/Name", icon.findtext("Name"))
                    self.put(f"{path}/LastModificationTime", seconds(icon.findtext("LastModificationTime")))
            elif element.tag not in {"Binaries", "HeaderHash"}:
                self.leaf("meta", element)

    def group(self, group):
        path = "group/" + hex_uuid(group.findtext("UUID"))
        for element in group:
            if element.tag == "Times":
                for child in element:
                    self.leaf(path, child)
            elif element.tag not in {"UUID", "Entry", "Group"}:
                self.leaf(path, element)
        for kind, name in (("Entry", "entries"), ("Group", "groups")):
            self.put(f"{path}/{name}", ",".join(hex_uuid(child.findtext("UUID")) for child in group.findall(kind)))
        for entry in group.findall("Entry"):
            self.entry(entry, "entry/" + hex_uuid(entry.findtext("UUID")))
        for child in group.findall("Group"):
            self.group(child)

    def entry(self, entry, path):
        for element in entry:
            if element.tag == "Times":
                for child in element:
                    self.leaf(path, child)
            elif element.tag == "String":
                value = element.find("Value")
                flag = value.get("ProtectInMemory") or value.get("Protected") or ""
                kind = "protected:" if flag.lower() == "true" else "plain:"
                self.records[f"{path}/String/{escaped(element.findtext('Key') or '')}"] = kind + (value.text or "")
            elif element.tag == "Binary":
                name = element.findtext("Key") or ""
                data = self.binary(element.find("Value"), path, name)
                self.records[f"{path}/Binary/{escaped(name)}"] = "<not exported>" if data is None else digest(data)
            elif element.tag == "AutoType":
                self.auto_type(element, path)
            elif element.tag == "History":
                for index, item in enumerate(element.findall("Entry")):
                    self.entry(item, f"{path}/history/{index}")
            else:
                self.leaf(path, element)
        for name in ("String", "Binary"):
            self.order(path, name, [element.findtext("Key") for element in entry.findall(name)])
        self.records[f"{path}/historyCount"] = str(len(entry.findall("History/Entry")))

    def auto_type(self, element, path):
        self.put(f"{path}/AutoTypeEnabled", (element.findtext("Enabled") or "").lower())
        self.put(f"{path}/DataTransferObfuscation", element.findtext("DataTransferObfuscation"))
        self.put(f"{path}/DefaultSequence", element.findtext("DefaultSequence"))
        for index, item in enumerate(element.findall("Association")):
            self.records[f"{path}/Association/{index}"] = (
                (item.findtext("Window") or "") + " -> " + (item.findtext("KeystrokeSequence") or ""))
