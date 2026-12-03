#!/usr/bin/env python3
"""Seed files for generate.sh: a pykeepass fixture of ../pykeepass/ with another cipher, KDF and, for 4.1, the
KDBX 4.1 features. KeePassXC then re-saves each seed: the committed files are written by KeePassXC (black box,
ADR 0002 §1); pykeepass 4.2.0 is used only through its public objects (`kp.kdbx` header container, `kp.tree` lxml tree).

Usage: seed.py SOURCE OUT CIPHER KDF VARIANT
  CIPHER  aes256 | chacha20 | twofish
  KDF     argon2d | argon2id | keep (AES-KDF: SOURCE is the AES-KDF fixture)
  VARIANT 4.0 | 4.1 (4.1 adds group tags, QualityCheck off, a named custom icon)
"""
import base64
import os
import struct
import sys
import uuid
import zlib

from pykeepass import PyKeePass

PASSWORD = "kadbix-fixture-1"  # throwaway, pykeepass/MANIFEST.md
# KDF UUIDs: docs/specs/README.md §1.2.
KDF_UUIDS = {
    "argon2d": bytes.fromhex("EF636DDF8C29444B91F7A9A403E30A0C"),
    "argon2id": bytes.fromhex("9E298B1956DB4773B23DFC3EC6F0A1E6"),
}
IV_LENGTH = {"aes256": 16, "chacha20": 12, "twofish": 16}  # kdbx.html: AES and Twofish blocks 16, ChaCha20 nonce 12
ICON_UUID = uuid.UUID("6b616462-6978-4669-7874-7572652d6963")  # synthetic, fixed
ICON_NAME = "Kadbix fixture icon"


def tiny_png() -> bytes:
    """A 1x1 opaque yellow PNG (PNG spec: signature, IHDR, IDAT, IEND)."""
    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    ihdr = struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0)
    idat = zlib.compress(b"\x00\xff\xd6\x00")
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b"")


def add_41_features(kp: PyKeePass) -> None:
    root = kp.tree.getroot()
    meta = root.find("Meta")
    icons = meta.find("CustomIcons")
    if icons is None:
        icons = meta.makeelement("CustomIcons", {})
        meta.append(icons)
    icon = icons.makeelement("Icon", {})
    for tag, text in (("UUID", base64.b64encode(ICON_UUID.bytes).decode()),
                      ("Data", base64.b64encode(tiny_png()).decode()),
                      ("Name", ICON_NAME)):
        child = icon.makeelement(tag, {})
        child.text = text
        icon.append(child)
    icons.append(icon)
    # Elements found through the public lxml tree (`kp.tree`), by name and title.
    element = root.xpath("/KeePassFile/Root/Group//Group[Name='Banking']")[0]
    for tag, text in (("CustomIconUUID", base64.b64encode(ICON_UUID.bytes).decode()), ("Tags", "finance;sample")):
        child = element.makeelement(tag, {})
        child.text = text
        element.insert(list(element).index(element.find("Times")), child)
    entry = root.xpath("//Group/Entry[String[Key='Title' and Value='Sample login']]")[0]
    quality = entry.makeelement("QualityCheck", {})
    quality.text = "False"
    entry.insert(list(entry).index(entry.find("Times")), quality)


def main() -> None:
    source, out, cipher, kdf, variant = sys.argv[1:6]
    kp = PyKeePass(source, password=PASSWORD)
    header = kp.kdbx.header.value.dynamic_header
    header.cipher_id.data = cipher
    header.encryption_iv.data = os.urandom(IV_LENGTH[cipher])
    if kdf != "keep":
        header.kdf_parameters.data.dict["$UUID"].value = KDF_UUIDS[kdf]
    if variant == "4.1":
        add_41_features(kp)
    kp.save(out)
    PyKeePass(out, password=PASSWORD)  # the seed must read back before KeePassXC sees it


if __name__ == "__main__":
    main()
