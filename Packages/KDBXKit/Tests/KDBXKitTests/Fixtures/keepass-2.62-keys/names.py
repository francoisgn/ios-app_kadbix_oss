#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""The input of `probe.exe sweep` (MANIFEST.md): names nobody chose, one per line, as code points in hexadecimal."""
import string
import unicodedata

ascii_text = string.printable[:95]
names = [""] + list(ascii_text) + [a + b for a in ascii_text for b in ascii_text]
names += [a + b + c for a in "fst" for b in string.ascii_letters for c in string.ascii_letters]
points = [
    p
    for r in (range(1, 0xD800), range(0xE000, 0x20000), range(0xE0000, 0xE01F0))
    for p in r
    if unicodedata.category(chr(p)) not in ("Cn", "Co")
]
names += map(chr, points)
for form in ("NFD", "NFKD", "NFC", "NFKC"):
    # One Hangul syllable in 28: they decompose by rule.
    names += [unicodedata.normalize(form, chr(p)) for p in points if not 0xAC00 <= p < 0xD7A4 or p % 28 == 0]
for name in dict.fromkeys(names):
    print(" ".join(f"{ord(c):04X}" for c in name))
