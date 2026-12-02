"""Builds xml-model.json (this folder) for LOT-010: the content each fixture's XML model must hold.

Every value comes from a black-box description of the fixtures, never from Kadbix: pykeepass/MANIFEST.md (content
written with pykeepass 4.2.0, read back with keepassxc-cli 2.7.6), its Twofish section (the KeePassXC 2.7.6 re-save adds
the entry "Added by keepassxc-cli", user dave), keepassxc-2.7.6/MANIFEST.md and keepassxc-2.7.6/password.expected.xml
(`keepassxc-cli export` of password.kdbx: root group name, tag spelling, the history item of "Sample login"),
inner-stream.json (otp URI, TimeOtp secret, attachment bytes, read with keepassxc-cli 2.7.6 by LOT-009).

Writers: "pykeepass" (the four pykeepass 4.0 files), "keepassxc-twofish" (the KeePassXC 4.0 re-save), "keepassxc31"
(the KeePassXC 2.7.6 KDBX 3.1 file password.kdbx). A record applies to the writers listed in its `writers` field.
Group paths are relative to the root group, joined with "/"; "" is the root group itself.

usage: python3 generate-xml-model.py out.json
"""
import base64
import datetime
import json
import struct
import sys

PY = "pykeepass/MANIFEST.md"
TWOFISH = "pykeepass/MANIFEST.md, Twofish section"
KXC = "keepassxc-2.7.6/MANIFEST.md"
EXPORT = "keepassxc-2.7.6/password.expected.xml (keepassxc-cli 2.7.6 export)"
STREAM = "inner-stream.json (keepassxc-cli 2.7.6 show -s --all, show -a otp, attachment-export)"
ALL = "pykeepass,keepassxc-twofish,keepassxc31"
V4 = "pykeepass,keepassxc-twofish"
OTP = "otpauth://totp/Example:alice?secret=JBSWY3DPEHPK3PXP&period=30&digits=6&issuer=Example"
NOTES = "Unicode check: é à ü ß 日本語 \U0001f510"
ATTACHMENT = b"Attachment payload: synthetic, 1 line.\n".hex()

records = [{"id": "provenance", "group": "header", "source": __doc__.split("\n\nusage")[0].replace("\n", " ")}]


def add(group, writers, source, **fields):
    records.append({"id": f"{group}-{sum(r['group'] == group for r in records)}", "group": group,
                    "writers": writers, "source": source, **fields})


# Root group name and the group tree below it.
add("root-name", "pykeepass,keepassxc-twofish", PY + " (keepassxc-cli ls -R shows Root)", text="Root")
add("root-name", "keepassxc31", EXPORT, text="Passwords")
add("groups", ALL, PY + "; " + KXC, paths="Banking;Banking/Nested")

# Entries per group, as a sorted ';'-joined title list.
add("entries", "pykeepass,keepassxc31", PY + "; " + KXC, path="", titles="KeePass TOTP fields;Sample login")
add("entries", "keepassxc-twofish", TWOFISH, path="", titles="Added by keepassxc-cli;KeePass TOTP fields;Sample login")
add("entries", ALL, PY + "; " + KXC, path="Banking", titles="Empty password entry")
add("entries", ALL, PY + "; " + KXC, path="Banking/Nested", titles="")

# Fields: (title, key, text, protected); protected = the file stores it as Protected="True".
FIELDS = [
    ("Sample login", "UserName", "alice@example.invalid", "false", PY),
    ("Sample login", "Password", "correct-horse-battery-staple", "true", PY),
    ("Sample login", "URL", "https://example.invalid/login", "false", PY),
    ("Sample login", "Notes", NOTES, "false", PY + " (Unicode notes) and " + EXPORT),
    ("Sample login", "Recovery code", "RC-0001-0002", "true", PY),
    ("Sample login", "otp", OTP, "true", STREAM),
    ("KeePass TOTP fields", "UserName", "bob", "false", PY),
    ("KeePass TOTP fields", "Password", "p@ss w0rd with spaces", "true", PY),
    ("KeePass TOTP fields", "TimeOtp-Secret-Base32", "JBSWY3DPEHPK3PXP", "true", STREAM),
    ("KeePass TOTP fields", "TimeOtp-Length", "8", "false", PY),
    ("KeePass TOTP fields", "TimeOtp-Period", "60", "false", PY),
    ("KeePass TOTP fields", "TimeOtp-Algorithm", "HMAC-SHA-256", "false", PY),
    ("Empty password entry", "UserName", "carol", "false", PY),
    ("Empty password entry", "Password", "", "true", PY + " (empty password, stored protected and empty)"),
]
for title, key, text, protected, source in FIELDS:
    add("field", ALL, source, title=title, key=key, text=text, protected=protected)
add("field", "keepassxc-twofish", TWOFISH, title="Added by keepassxc-cli", key="UserName", text="dave", protected="false")

# Tags as a sorted ';'-joined set (pykeepass writes "web;sample", KeePassXC "sample,web").
add("tags", ALL, PY + "; " + EXPORT, title="Sample login", tags="sample;web")

# Attachments: entry, key, pool content.
add("attachment", ALL, STREAM, title="Sample login", key="note.txt", content=ATTACHMENT)

# History: entry, number of items, the oldest item's password.
add("history", ALL, PY, title="KeePass TOTP fields", count="1", password="first-password-before-edit")
add("history", V4, PY + " (no history on Sample login)", title="Sample login", count="0", password="")
add("history", "keepassxc31", EXPORT + " (KeePassXC kept a history item of Sample login)",
    title="Sample login", count="1", password="correct-horse-battery-staple")

# Timestamps (KDBX 4: Base64 of a little-endian Int64 count of seconds since 0001-01-01 00:00:00 UTC, XSD TDateTime and
# kdbx_4.html; KDBX 3.1: ISO 8601 text, derived/KEEFORGE-132966f.md G1.7), computed with Python's proleptic Gregorian
# `datetime`, independent of Kadbix.
EPOCH = datetime.datetime(1, 1, 1, tzinfo=datetime.timezone.utc)
TIME_SOURCE = "Python 3 datetime (proleptic Gregorian), XSD TDateTime"
for iso in ["0001-01-01T00:00:00Z", "1970-01-01T00:00:00Z", "2001-01-01T00:00:00Z", "2026-12-02T09:15:40Z",
            "9999-12-31T23:59:59Z"]:
    when = datetime.datetime.strptime(iso, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc)
    seconds = int((when - EPOCH).total_seconds())
    add("timestamp", ALL, TIME_SOURCE, iso=iso, seconds=str(seconds),
        base64=base64.b64encode(struct.pack("<q", seconds)).decode())
# A value pykeepass wrote (every Times field of the Banking group of kdbx40-argon2d-aes.kdbx), decoded with Python.
FIXTURE_TIME = "YNmh4g4AAAA="
seconds = struct.unpack("<q", base64.b64decode(FIXTURE_TIME))[0]
add("timestamp", "pykeepass", TIME_SOURCE + "; value pykeepass wrote in every Times field of the Banking group of kdbx40-argon2d-aes.kdbx",
    iso=(EPOCH + datetime.timedelta(seconds=seconds)).strftime("%Y-%m-%dT%H:%M:%SZ"), seconds=str(seconds),
    base64=FIXTURE_TIME)

with open(sys.argv[1], "w", encoding="utf-8") as out:
    json.dump(records, out, ensure_ascii=False, indent=2)
    out.write("\n")
