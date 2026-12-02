"""Builds kdbx4-keys.json (this folder): the KDBX 4 key schedule of https://keepass.info/help/kb/kdbx.html
(docs/specs/README.md §1.2), computed with Python's hashlib/hmac only, from synthetic inputs (formulas, not keys).

usage: python3 -I generate-kdbx4-keys.py out.json
"""
import hashlib
import hmac
import json
import struct
import sys

SPEC = "https://keepass.info/help/kb/kdbx.html (Key computation, HMAC block stream), computed with Python hashlib/hmac"
seed = bytes((7 * i + 3) & 0xFF for i in range(32))
transformed = bytes((13 * i + 1) & 0xFF for i in range(32))
base = hashlib.sha512(seed + transformed + b"\x01").digest()
data = b"Kadbix block payload"

records = [
    {"id": "inputs", "group": "input", "source": "synthetic: S[i] = 7i+3, T[i] = 13i+1 (mod 256)",
     "masterSeed": seed.hex(), "transformedKey": transformed.hex()},
    {"id": "cipher-key", "group": "key", "source": SPEC + ": SHA-256(S || T)",
     "hex": hashlib.sha256(seed + transformed).hexdigest()},
    {"id": "hmac-base", "group": "key", "source": SPEC + ": SHA-512(S || T || 0x01)", "hex": base.hex()},
    {"id": "header-hmac-key", "group": "key", "source": SPEC + ": SHA-512(0xFFFFFFFFFFFFFFFF || base)",
     "hex": hashlib.sha512(b"\xff" * 8 + base).hexdigest()},
]
for index in (0, 1, 0x0102030405060708):
    key = hashlib.sha512(struct.pack("<Q", index) + base).digest()
    records.append({"id": f"block-key-{index}", "group": "key", "index": str(index),
                    "source": SPEC + ": SHA-512(UInt64 LE i || base)", "hex": key.hex()})
    message = struct.pack("<Q", index) + struct.pack("<i", len(data)) + data
    records.append({"id": f"block-hmac-{index}", "group": "block", "index": str(index), "text": data.decode(),
                    "source": SPEC + ": HMAC-SHA-256(block key, UInt64 LE i || Int32 LE size || data)",
                    "hex": hmac.new(key, message, hashlib.sha256).hexdigest()})

with open(sys.argv[1], "w") as out:
    json.dump(records, out, indent=2)
    out.write("\n")
