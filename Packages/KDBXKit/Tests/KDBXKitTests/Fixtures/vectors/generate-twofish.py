"""Builds twofish.json (this folder) from the Twofish authors' test-value diskette, downloaded by hand from
https://www.schneier.com/wp-content/uploads/2015/12/twofish-kat.zip (linked from
https://www.schneier.com/academic/twofish/). Only its data files are read (ECB_*.TXT, CBC_*_M.TXT), never code.
Only the KEYSIZE=256 sections are kept: KDBX uses Twofish with a 256-bit key only.

usage: generate-twofish.py <folder with the unzipped .TXT files> out.json
"""
import json
import os
import re
import sys

folder = sys.argv[1]
ZIP = "https://www.schneier.com/wp-content/uploads/2015/12/twofish-kat.zip"
ZIP_SHA256 = "b2d05566e5651585a45b06648b4bede3cd0703e05316db2c047f1e2d188875e5"
MCT_PER_FILE = 3  # outer iterations kept per Monte Carlo file: 10 000 block operations each


def section_256(name):
    """The lines of the KEYSIZE=256 section of one file."""
    text = open(os.path.join(folder, name), encoding="ascii").read().replace("\r", "")
    start = text.index("KEYSIZE=256")
    return text[start:].splitlines()


def records(lines):
    """Groups `NAME=value` lines into records; a record ends with the field that closes it (CT or PT)."""
    out, current, inherited = [], {}, {}
    for line in lines:
        match = re.match(r"^(I|KEY|IV|PT|CT)=([0-9A-Fa-f]*)$", line.strip())
        if not match:
            continue
        name, value = match.groups()
        current[name] = value.lower()
        if name in ("KEY", "PT") and "I" not in current:
            inherited[name] = value.lower()  # section-wide KEY (ECB_VT) or PT (ECB_VK)
        merged = {**inherited, **current}
        if "I" in current and "CT" in merged and "PT" in merged and "KEY" in merged:
            out.append(merged)
            current = {}
    return out


vectors = [{
    "id": "provenance",
    "group": "header",
    "source": ZIP + " (sha256 " + ZIP_SHA256 + ", files dated 1998-06-09)",
    "description": "Twofish KAT and Monte Carlo values, KEYSIZE=256 sections only; hex strings as printed (bytes in "
                   "file order); subkeys and S-box key words as the 8-digit words printed by ECB_IVAL.TXT",
    "paper": "B. Schneier, J. Kelsey, D. Whiting, D. Wagner, C. Hall, N. Ferguson, \"Twofish: A 128-Bit Block "
             "Cipher\", 15 June 1998, https://www.schneier.com/wp-content/uploads/2016/02/paper-twofish-paper.pdf",
    "mct": "Monte Carlo procedure: NIST, \"Description of Known Answer Tests and Monte Carlo Tests for AES Candidate "
           "Algorithm Submissions\", 1998, §4.3 (CBC encrypt) and §4.4 (CBC decrypt); first "
           + str(MCT_PER_FILE) + " outer iterations kept"
}]

for name, group in (("ECB_TBL.TXT", "ecb-tbl"), ("ECB_VK.TXT", "ecb-vk"), ("ECB_VT.TXT", "ecb-vt")):
    for rec in records(section_256(name)):
        vectors.append({"id": f"{group}-{rec['I']}", "group": group, "source": name + " KEYSIZE=256 I=" + rec["I"],
                        "key": rec["KEY"], "pt": rec["PT"], "ct": rec["CT"]})

# ECB_IVAL.TXT: the key schedule printout (S-box key words S0..S3, then subkeys K0..K39 in pairs) and the result.
ival = section_256("ECB_IVAL.TXT")
sbox, subkeys, mode = [], [], None
for line in ival:
    if "S-box key" in line:
        mode = "sbox"
        continue
    if "Subkeys" in line:
        mode = "subkeys"
        continue
    if mode == "sbox":
        match = re.search(r"-->\s+([0-9A-F]{8})", line)
        if match:
            sbox.append(match.group(1).lower())
            continue
    if mode == "subkeys":
        match = re.match(r"^;\s+([0-9A-F]{8}) ([0-9A-F]{8})", line)
        if match:
            subkeys += [w.lower() for w in match.groups()]
            continue
    if line.startswith("PT="):
        break
ivalue = {k: v for k, v in (line.split("=", 1) for line in ival if re.match(r"^(KEY|PT|CT)=", line))}
assert len(sbox) == 4 and len(subkeys) == 40, (len(sbox), len(subkeys))
vectors.append({"id": "ecb-ival-256", "group": "ecb-ival", "source": "ECB_IVAL.TXT KEYSIZE=256",
                "key": ivalue["KEY"].lower(), "pt": ivalue["PT"].lower(), "ct": ivalue["CT"].lower(),
                "sboxKeyWords": " ".join(sbox), "subkeyWords": " ".join(subkeys)})

for name, group in (("CBC_E_M.TXT", "cbc-encrypt-mct"), ("CBC_D_M.TXT", "cbc-decrypt-mct")):
    for rec in records(section_256(name))[:MCT_PER_FILE]:
        vectors.append({"id": f"{group}-{rec['I']}", "group": group, "source": name + " KEYSIZE=256 I=" + rec["I"],
                        "key": rec["KEY"], "iv": rec["IV"], "pt": rec["PT"], "ct": rec["CT"]})

with open(sys.argv[2], "w", encoding="utf-8") as out:
    json.dump(vectors, out, indent=2, ensure_ascii=False)
    out.write("\n")
print({g: sum(1 for v in vectors if v["group"] == g) for g in sorted({v["group"] for v in vectors})})
