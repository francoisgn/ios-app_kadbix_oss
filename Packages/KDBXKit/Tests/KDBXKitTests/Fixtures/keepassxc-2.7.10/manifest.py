#!/usr/bin/env python3
"""Writes Fixtures/vectors/keepassxc-2.7.10.json for each file of generate.sh: from keepassxc-cli, `db-info` (cipher,
KDF) and `export -f xml` (tree, titles, 4.1 features); from this script's own walk of the bytes, the version, header
fields 2 and 3, the HMAC blocks and the SHA-256. Nothing from KDBXKit.
Every value is a string (tests read [[String: String]]). Usage: manifest.py WORKDIR OUT NAME...
"""
import hashlib
import json
import re
import struct
import sys
import xml.etree.ElementTree as ET

SOURCE = ("keepassxc-cli 2.7.10 (macOS), generate.sh: db-info (cipher, KDF), export -f xml (tree, titles, 4.1 "
          "features), attachment-export; manifest.py's own byte walk (version, header fields 2 and 3, HMAC blocks, "
          "SHA-256)")


def header_fields(data: bytes) -> dict:
    """KDBX 4 outer header after the 12-byte preamble: id (1 byte), length (4 bytes LE), value; id 0 ends it
    (kdbx.html, docs/specs/README.md §1.2). A plain TLV walk, independent of KDBXKit."""
    fields, offset = {}, 12
    while True:
        field_id, length = data[offset], struct.unpack_from("<I", data, offset + 1)[0]
        fields[field_id] = data[offset + 5:offset + 5 + length]
        offset += 5 + length
        if field_id == 0:
            fields["end"] = offset
            return fields


def hmac_blocks(data: bytes, header_end: int) -> tuple:
    """Data blocks and bytes after the final empty block (G17): after the header, its SHA-256 and HMAC (64 bytes),
    blocks are HMAC (32) ‖ size (4, LE) ‖ data until size 0 (kdbx.html)."""
    offset, blocks = header_end + 64, 0
    while True:
        size = struct.unpack_from("<I", data, offset + 32)[0]
        offset += 36 + size
        if size == 0:
            return blocks, len(data) - offset
        blocks += 1


def cipher(info: str) -> str:
    for label, value in (("AES 256", "aes256"), ("ChaCha20", "chacha20"), ("Twofish", "twofish")):
        if label in info:
            return value
    raise SystemExit(f"unknown cipher in db-info: {info!r}")


def kdf(info: str) -> dict:
    # Language-neutral: the CLI prints in the system language ("2 cycles, 1024 Ko" / "2 rounds, 1024 KB").
    match = re.search(r"(Argon2id|Argon2d) \((\d+) [^,]+, (\d+) [KkMm]", info)
    if match:
        return {"kdf": match.group(1).lower(), "iterations": match.group(2), "memoryKiB": match.group(3)}
    match = re.search(r"AES \((\d+) ", info)
    if match:
        return {"kdf": "aeskdf", "rounds": match.group(1)}
    raise SystemExit(f"unknown KDF in db-info: {info!r}")


def tree(path: str) -> dict:
    data = open(path, "rb").read()
    # The export is KeePassXC's, made locally by generate.sh; a DTD is still refused before parsing (no entity is ever
    # declared, the same rule as KDBXKit's reader), so the stdlib parser meets no XXE or entity expansion.
    if b"<!DOCTYPE" in data or b"<!ENTITY" in data:
        raise SystemExit(f"{path}: DTD in a KeePassXC export, refused")
    root = ET.fromstring(data)  # nosemgrep: python.lang.security.use-defused-xml-parse.use-defused-xml-parse
    top = root.find("Root/Group")
    groups, entries, tags, quality, icon_groups = [], {}, {}, [], []

    def walk(group, prefix):
        titles = []
        for entry in group.findall("Entry"):
            fields = {s.findtext("Key"): s.findtext("Value") or "" for s in entry.findall("String")}
            titles.append(fields.get("Title", ""))
            if entry.findtext("QualityCheck") == "False":
                quality.append(fields.get("Title", ""))
        entries[prefix] = ";".join(sorted(titles))
        for child in group.findall("Group"):
            name = child.findtext("Name")
            path = name if not prefix else f"{prefix}/{name}"
            groups.append(path)
            if child.findtext("Tags"):
                tags[path] = child.findtext("Tags")
            if child.findtext("CustomIconUUID"):
                icon_groups.append(path)
            walk(child, path)

    walk(top, "")
    icons = [i.findtext("Name") or "" for i in root.findall("Meta/CustomIcons/Icon")]
    return {"root": top.findtext("Name"), "groups": ";".join(sorted(groups)), "entries": entries, "tags": tags,
            "qualityCheckOff": ";".join(sorted(quality)), "iconNames": ";".join(icons),
            "iconGroups": ";".join(sorted(icon_groups))}


def main() -> None:
    work, out, names = sys.argv[1], sys.argv[2], sorted(sys.argv[3:])  # stable order: diffs show real changes
    records = []
    for name in names:
        data = open(f"{work}/{name}.kdbx", "rb").read()
        minor, major = struct.unpack_from("<HH", data, 8)  # kdbx.html: signature 1, 2, then minor, major (LE)
        info = open(f"{work}/{name}.dbinfo", encoding="utf-8").read().replace("\xa0", " ")  # localized output
        model = tree(f"{work}/{name}.xml")
        fields = header_fields(data)
        record = {"id": name, "group": "file", "source": SOURCE, "file": f"{name}.kdbx", "version": f"{major}.{minor}",
                  "cipher": cipher(info), "cipherUUID": fields[2].hex().upper(),
                  "compression": str(struct.unpack("<I", fields[3])[0]),
                  "dataBlocks": str(hmac_blocks(data, fields["end"])[0]),
                  "trailingBytes": str(hmac_blocks(data, fields["end"])[1]), "sha256": hashlib.sha256(data).hexdigest(),
                  "keyFile": f"{name}.keyx" if name.endswith("-keyfile") else "",
                  "root": model["root"], "groups": model["groups"],
                  "qualityCheckOff": model["qualityCheckOff"], "iconNames": model["iconNames"],
                  "iconGroups": model["iconGroups"],
                  "groupTags": ";".join(f"{k}={v}" for k, v in sorted(model["tags"].items()))}
        record.update(kdf(info))
        for path, titles in sorted(model["entries"].items()):
            record[f"entries:{path}"] = titles
        if name.endswith("-attachment"):
            blob = open(f"{work}/large.bin", "rb").read()
            record.update({"attachmentEntry": "Sample login", "attachmentName": "large.bin",
                           "attachmentBytes": str(len(blob)), "attachmentSHA256": hashlib.sha256(blob).hexdigest()})
        records.append(record)

    with open(out, "w", encoding="utf-8") as handle:
        json.dump(records, handle, indent=1, ensure_ascii=False)
        handle.write("\n")
    print(f"{len(records)} records -> {out}")


if __name__ == "__main__":
    main()
