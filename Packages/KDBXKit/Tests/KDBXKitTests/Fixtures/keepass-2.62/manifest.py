#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Writes Fixtures/vectors/keepass-2.62.json for the files of generate.sh.

Expected values come from KeePass 2.62 itself (generate.exe inspect: KeePass re-opens each file and reports the cipher,
the KDF and its parameters, the compression, and writes its own plain XML export) and from this script's walk of the
bytes (version, header fields 2 and 3, HMAC blocks, bytes after the final block, SHA-256; for AES-KDF files, the
inner header decrypted independently). Nothing from KDBXKit. The byte walk and the XML tree helpers are the KeePassXC
set's (../keepassxc-2.7.10/manifest.py), imported, not copied.

Records: one "file" record per file (same fields as keepassxc-2.7.10.json, plus Argon2 parallelism and version, the
inner stream ID where decrypted here, and the content check), then the content records ("field", "history",
"attachment", "tags") read from KeePass's export of the first file; every other file's export must hold the same
content, and that content must equal the pykeepass set's (../vectors/xml-model.json), or this script fails. Last,
four "argon2" records: KeePass's Argon2 tags from WORKDIR/argon2.tsv (generate.sh), m < 8p included (#57).
Every value is a string (tests read [[String: String]]). Usage: manifest.py WORKDIR OUT PASSWORD NAME...
"""
import base64
import gzip
import hashlib
import hmac
import importlib.util
import json
import os
import struct
import sys
import xml.etree.ElementTree as ET

sys.dont_write_bytecode = True  # no __pycache__ in the fixtures folder
HERE = os.path.dirname(os.path.abspath(__file__))
SPEC = importlib.util.spec_from_file_location("xc", os.path.join(HERE, "..", "keepassxc-2.7.10", "manifest.py"))
xc = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(xc)  # its main() runs only as a script

SOURCE = ("KeePass 2.62 (KeePass.exe of KeePass-2.62.zip on Mono), generate.sh: generate.exe inspect (KeePass re-opens "
          "the file: cipher, KDF and parameters, compression; its plain XML export: tree, titles, content, 4.1 "
          "features); manifest.py's own byte walk (version, header fields 2 and 3, HMAC blocks, SHA-256, AES-KDF "
          "inner header)")
CIPHERS = {"AES/Rijndael (256-bit key, FIPS 197)": "aes256", "ChaCha20 (256-bit key, RFC 8439)": "chacha20"}
KDFS = {"AES-KDF": "aeskdf", "Argon2d": "argon2d", "Argon2id": "argon2id"}


def info(path: str) -> dict:
    with open(path, encoding="utf-8") as handle:
        return dict(line.rstrip("\n").split("=", 1) for line in handle if "=" in line)


def export(path: str) -> ET.Element:
    data = open(path, "rb").read()
    # KeePass's export, made locally by generate.sh; a DTD is still refused before parsing (same rule as
    # ../keepassxc-2.7.10/manifest.py), so the stdlib parser meets no XXE or entity expansion.
    if b"<!DOCTYPE" in data or b"<!ENTITY" in data:
        raise SystemExit(f"{path}: DTD in a KeePass export, refused")
    return ET.fromstring(data)  # nosemgrep: python.lang.security.use-defused-xml-parse.use-defused-xml-parse


def content(root: ET.Element) -> list:
    """The content records of one export: every String of every entry (protection from ProtectInMemory), history
    counts and passwords, entry tags, attachment bytes (Meta/Binaries pool, GZip when Compressed="True")."""
    pool = {}
    for binary in root.findall("Meta/Binaries/Binary"):
        raw = base64.b64decode(binary.text or "")
        pool[binary.get("ID")] = gzip.decompress(raw) if binary.get("Compressed") == "True" else raw
    records = []
    for entry in root.iter("Entry"):
        if entry in {e for h in root.iter("History") for e in h}:
            continue
        strings = {s.findtext("Key"): s.find("Value") for s in entry.findall("String")}
        title = strings["Title"].text or ""
        for key in sorted(strings):
            if key == "Title":
                continue
            value = strings[key]
            records.append({"group": "field", "title": title, "key": key, "text": value.text or "",
                            "protected": "true" if value.get("ProtectInMemory") == "True" else "false"})
        history = entry.findall("History/Entry")
        passwords = [next((s.findtext("Value") or "" for s in h.findall("String") if s.findtext("Key") == "Password"),
                          "") for h in history]
        records.append({"group": "history", "title": title, "count": str(len(history)),
                        "password": ";".join(passwords)})
        if entry.findtext("Tags"):
            records.append({"group": "tags", "title": title, "tags": entry.findtext("Tags")})
        for binary in entry.findall("Binary"):
            blob = pool[binary.find("Value").get("Ref")]
            # Small attachments as hex (the record shape of xml-model.json), large ones as size and SHA-256.
            item = {"group": "attachment", "title": title, "key": binary.findtext("Key")}
            item.update({"content": blob.hex()} if len(blob) <= 1024 else
                        {"bytes": str(len(blob)), "sha256": hashlib.sha256(blob).hexdigest()})
            records.append(item)
    return records


def pykeepass_content() -> dict:
    """(title, key) -> (text, protected) of the pykeepass set (../vectors/xml-model.json): the same content."""
    with open(os.path.join(HERE, "..", "vectors", "xml-model.json"), encoding="utf-8") as handle:
        model = json.load(handle)
    return {(r["title"], r["key"]): (r["text"], r["protected"]) for r in model
            if r["group"] == "field" and "pykeepass" in r["writers"].split(",")}


def inner_stream_id(data: bytes, fields: dict, password: str) -> str:
    """KDBX 4 with AES-KDF only (no Argon2 in the Python standard library): derive the keys, check the header HMAC,
    decrypt the first HMAC block and read inner header field 1 (kdbx.html; docs/specs/README.md §1.2). Needs the
    `cryptography` package for AES and ChaCha20; independent of KDBXKit."""
    from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes  # noqa: PLC0415

    kdf = fields[11]
    seed = kdf[kdf.index(b"S\x20\x00\x00\x00") + 5:][:32]
    rounds = struct.unpack_from("<Q", kdf, kdf.index(b"R\x08\x00\x00\x00") + 5)[0]
    composite = hashlib.sha256(hashlib.sha256(password.encode()).digest()).digest()
    encryptor = Cipher(algorithms.AES(seed), modes.ECB()).encryptor()
    transformed = composite
    for _ in range(rounds):
        transformed = encryptor.update(transformed)
    transformed = hashlib.sha256(transformed).digest()
    master_seed = fields[4]
    cipher_key = hashlib.sha256(master_seed + transformed).digest()
    hmac_base = hashlib.sha512(master_seed + transformed + b"\x01").digest()

    def block_key(index: int) -> bytes:
        return hashlib.sha512(struct.pack("<Q", index) + hmac_base).digest()

    end = fields["end"]
    if hmac.new(block_key(0xFFFFFFFFFFFFFFFF), data[:end], hashlib.sha256).digest() != data[end + 32:end + 64]:
        raise SystemExit("header HMAC mismatch: wrong password?")
    offset, ciphertext, index = end + 64, b"", 0
    while True:
        tag, size = data[offset:offset + 32], struct.unpack_from("<I", data, offset + 32)[0]
        block = data[offset + 36:offset + 36 + size]
        expected = hmac.new(block_key(index), struct.pack("<Q", index) + struct.pack("<I", size) + block,
                            hashlib.sha256).digest()
        if tag != expected:
            raise SystemExit(f"block {index} HMAC mismatch")
        if size == 0:
            break
        ciphertext += block
        offset, index = offset + 36 + size, index + 1
    iv = fields[7]
    if fields[2].hex().upper() == "31C1F2E6BF714350BE5805216AFC5AFF":
        decryptor = Cipher(algorithms.AES(cipher_key), modes.CBC(iv)).decryptor()
        plain = decryptor.update(ciphertext) + decryptor.finalize()
        plain = plain[:-plain[-1]]
    else:
        decryptor = Cipher(algorithms.ChaCha20(cipher_key, b"\x00" * 4 + iv), mode=None).decryptor()
        plain = decryptor.update(ciphertext)
    if struct.unpack("<I", fields[3])[0] == 1:
        plain = gzip.decompress(plain)
    if plain[0] != 1:
        raise SystemExit("inner header does not start with field 1")
    return str(struct.unpack_from("<I", plain, 5)[0])


def main() -> None:
    work, out, password, names = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
    names = sorted(names)  # stable order: diffs show real changes
    records, reference = [], None
    reference_content = pykeepass_content()
    for name in names:
        data = open(f"{work}/{name}.kdbx", "rb").read()
        minor, major = struct.unpack_from("<HH", data, 8)  # kdbx.html: signature 1, 2, then minor, major (LE)
        report = info(f"{work}/{name}.info")
        model = xc.tree(f"{work}/{name}.xml")
        fields = xc.header_fields(data)
        blocks, trailing = xc.hmac_blocks(data, fields["end"])
        record = {"id": name, "group": "file", "source": SOURCE, "file": f"{name}.kdbx", "version": f"{major}.{minor}",
                  "cipher": CIPHERS[report["cipherName"]], "cipherUUID": fields[2].hex().upper(),
                  "compression": str(struct.unpack("<I", fields[3])[0]),
                  "dataBlocks": str(blocks), "trailingBytes": str(trailing), "sha256": hashlib.sha256(data).hexdigest(),
                  "keyFile": f"{name}.keyx" if name.endswith("-keyfile") else "",
                  "root": model["root"], "groups": model["groups"],
                  "qualityCheckOff": model["qualityCheckOff"], "iconNames": model["iconNames"],
                  "iconGroups": model["iconGroups"],
                  "groupTags": ";".join(f"{k}={v}" for k, v in sorted(model["tags"].items())),
                  "kdf": KDFS[report["kdfName"]]}
        if report["cipherUUID"] != record["cipherUUID"] or report["compression"] != record["compression"]:
            raise SystemExit(f"{name}: KeePass's report and the header disagree")
        if record["kdf"] == "aeskdf":
            record["rounds"] = report["kdf.R"]
            if not record["keyFile"]:
                record["innerStreamID"] = inner_stream_id(data, fields, password)
        else:
            memory = int(report["kdf.M"])
            record.update({"iterations": report["kdf.I"], "memoryKiB": str(memory // 1024),
                           "parallelism": report["kdf.P"], "argon2Version": f"{int(report['kdf.V']):#04x}"})
        for path, titles in sorted(model["entries"].items()):
            record[f"entries:{path}"] = titles

        items = content(export(f"{work}/{name}.xml"))
        large = [i for i in items if i["group"] == "attachment" and i["key"] == "large.bin"]
        items = [i for i in items if i not in large]
        if large:
            blob = open(f"{work}/large.bin", "rb").read()
            if large[0]["sha256"] != hashlib.sha256(blob).hexdigest():
                raise SystemExit(f"{name}: large.bin does not read back through KeePass")
            record.update({"attachmentEntry": large[0]["title"], "attachmentName": "large.bin",
                           "attachmentBytes": large[0]["bytes"], "attachmentSHA256": large[0]["sha256"]})
        if reference is None:
            reference = items
            for item in items:
                if item["group"] == "field" and reference_content.get((item["title"], item["key"])) != (
                        item["text"], item["protected"]):
                    raise SystemExit(f"{name}: {item['title']}/{item['key']} differs from the pykeepass content")
            if len([i for i in items if i["group"] == "field"]) != len(reference_content):
                raise SystemExit(f"{name}: not the pykeepass set's field count")
        elif items != reference:
            raise SystemExit(f"{name}: KeePass's export holds other content than {names[0]}")
        records.append(record)

    for index, item in enumerate(reference or []):
        records.append({"id": f"{item['group']}-{index}", "source": f"KeePass 2.62 export of every file "
                        f"(identical), equal to the pykeepass set (xml-model.json)", **item})
    # Argon2 tags from KeePass (generate.exe argon2, generate.sh), m < 8p included: data for #57 / LOT-005b.
    with open(f"{work}/argon2.tsv", encoding="utf-8") as handle:
        for index, line in enumerate(handle):
            kind, version, iterations, kib, lanes, password_text, salt, tag = line.rstrip("\n").split("\t")
            records.append({"id": f"argon2-{index}", "group": "argon2",
                            "source": "KeePass 2.62 Argon2Kdf.Transform (generate.exe argon2); 32-byte tag, ASCII "
                                      "password and salt, no secret or associated data",
                            "type": kind, "version": f"0x{version}", "iterations": iterations, "memoryKiB": kib,
                            "parallelism": lanes, "password": password_text, "salt": salt, "tag": tag})
    with open(out, "w", encoding="utf-8") as handle:
        json.dump(records, handle, indent=1, ensure_ascii=False)
        handle.write("\n")
    print(f"{len(records)} records -> {out}")


if __name__ == "__main__":
    main()
