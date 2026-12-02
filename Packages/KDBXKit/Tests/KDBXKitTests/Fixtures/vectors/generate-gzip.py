"""Builds gzip.json (this folder): GZip members (RFC 1952) written by Python's gzip module, an implementation
independent of Kadbix, used as black-box decompression vectors (KDBX compression flag 1, docs/specs/README.md §1.2).

usage: python3 -I generate-gzip.py out.json
"""
import gzip
import json
import sys

SOURCE = "Python 3 gzip.compress(mtime=0), RFC 1952"
text = "Kadbix GZip vector: <KeePassFile> é 日本語 " * 20
first, second = "first member, ", "second member"

records = [
    {"id": "text", "group": "single", "source": SOURCE, "text": text,
     "hex": gzip.compress(text.encode(), mtime=0).hex()},
    {"id": "empty", "group": "single", "source": SOURCE + ", empty input", "text": "",
     "hex": gzip.compress(b"", mtime=0).hex()},
    {"id": "two-members", "group": "multi", "source": SOURCE + ", two members concatenated (RFC 1952 §2.2)",
     "text": first + second,
     "hex": (gzip.compress(first.encode(), mtime=0) + gzip.compress(second.encode(), mtime=0)).hex()},
]

with open(sys.argv[1], "w") as out:
    json.dump(records, out, indent=2, ensure_ascii=False)
    out.write("\n")
