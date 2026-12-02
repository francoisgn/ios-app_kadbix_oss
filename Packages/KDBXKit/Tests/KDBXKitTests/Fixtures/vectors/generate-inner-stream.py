"""Builds inner-stream.json (this folder) for LOT-009: the inner header binary and the inner-stream protected values of
the fixtures, and synthetic inner-stream vectors made with an independent stream cipher implementation.

Fixture values come from black-box reads, not from Kadbix: pykeepass/MANIFEST.md (password, Recovery code, history
password) and keepassxc-cli 2.7.6 (`show -s --all`, `show -a otp`, `attachment-export --stdout`; QT_QPA_PLATFORM=offscreen).
The order is the document order of the `<Value Protected="True">` elements in each file's XML, read from the element
names around them (`<Key>`, `History`), never from decrypted bytes.

Synthetic vectors: pycryptodome 3.21.0 (`Crypto.Cipher.Salsa20`, `Crypto.Cipher.ChaCha20`, used as black-box tools in a
throwaway venv) keyed as kdbx.html "Inner encryption" says: Salsa20 key SHA-256(K), nonce E8 30 09 4B 97 20 5D 2A;
ChaCha20 H = SHA-512(K), key H[0:32], nonce H[32:44] (12-byte nonce: pycryptodome's RFC 7539 variant, counter 0).
The values are encrypted as one continuous stream, in order.

usage: python3 generate-inner-stream.py out.json
"""
import base64
import hashlib
import json
import sys

from Crypto.Cipher import ChaCha20, Salsa20

MANIFEST = "pykeepass/MANIFEST.md"
CLI = "keepassxc-cli 2.7.6 show -s --all / show -a otp"
OTP = "otpauth://totp/Example:alice?secret=JBSWY3DPEHPK3PXP&period=30&digits=6&issuer=Example"

# (key, plaintext, source) per protected value, in document order.
SAMPLE_PASSWORD = ("Password", "correct-horse-battery-staple", MANIFEST + " (Sample login)")
RECOVERY = ("Recovery code", "RC-0001-0002", MANIFEST + " and " + CLI)
OTP_VALUE = ("otp", OTP, CLI)
BOB_HISTORY = ("Password", "first-password-before-edit", MANIFEST + " (history item of KeePass TOTP fields)")
BOB_PASSWORD = ("Password", "p@ss w0rd with spaces", MANIFEST + " (KeePass TOTP fields)")
TOTP_SECRET = ("TimeOtp-Secret-Base32", "JBSWY3DPEHPK3PXP", CLI)
CAROL = ("Password", "", MANIFEST + " (Empty password entry: empty, consumes no keystream)")
DAVE = ("Password", "", "pykeepass/MANIFEST.md Twofish section (Added by keepassxc-cli, no password)")

ORDERS = {
    # pykeepass 4.2.0: group Banking (and its entry) before the root entries; history before the current strings.
    "pykeepass": [CAROL, SAMPLE_PASSWORD, OTP_VALUE, RECOVERY, BOB_HISTORY, BOB_PASSWORD, TOTP_SECRET],
    # KeePassXC 2.7.6 re-save: root entries first (dave last of them), history after the current strings, then Banking.
    "keepassxc": [SAMPLE_PASSWORD, RECOVERY, OTP_VALUE, BOB_PASSWORD, TOTP_SECRET, BOB_HISTORY, DAVE, CAROL],
}

SYNTHETIC_TEXTS = ["first value", "", "é à ü ß 日本語 🔐", "x" * 100, "last"]


def synthetic(stream_id):
    inner_key = hashlib.sha512(b"kadbix-lot-009-synthetic-inner-key").digest()
    if stream_id == 2:
        cipher = Salsa20.new(key=hashlib.sha256(inner_key).digest(), nonce=bytes.fromhex("e830094b97205d2a"))
        name = "salsa20"
    else:
        h = hashlib.sha512(inner_key).digest()
        cipher = ChaCha20.new(key=h[0:32], nonce=h[32:44])
        name = "chacha20"
    out = []
    for n, text in enumerate(SYNTHETIC_TEXTS):
        masked = cipher.encrypt(text.encode("utf-8"))
        out.append({
            "id": f"synthetic-{name}-{n}",
            "group": f"synthetic-{name}",
            "source": "pycryptodome 3.21.0, one continuous stream (see provenance)",
            "stream-id": str(stream_id),
            "key": inner_key.hex(),
            "text": text,
            "base64": base64.b64encode(masked).decode(),
        })
    return out


records = [{
    "id": "provenance",
    "group": "header",
    "source": __doc__.split("\n\nusage")[0].replace("\n", " "),
}, {
    "id": "attachment-note.txt",
    "group": "binary",
    "source": "keepassxc-cli 2.7.6 attachment-export --stdout <file> 'Sample login' note.txt; MANIFEST.md (protect-in-memory flag 0x01 as pykeepass and KeePassXC wrote it)",
    "flags": "1",
    "content": b"Attachment payload: synthetic, 1 line.\n".hex(),
}]
for writer, order in ORDERS.items():
    for n, (key, text, source) in enumerate(order):
        records.append({"id": f"{writer}-{n}", "group": f"protected-{writer}", "source": source, "key": key, "text": text})
records += synthetic(2) + synthetic(3)

with open(sys.argv[1], "w", encoding="utf-8") as out:
    json.dump(records, out, ensure_ascii=False, indent=2)
    out.write("\n")
