"""Builds chacha20-salsa20.json (this folder) from the standards, downloaded by hand: RFC 8439 text, the Salsa20
spec PDF converted with `pdftotext -layout`, and the two eSTREAM mirrors named in the JSON header record.

usage: gen.py rfc8439.txt salsa-spec.txt galois.tv nacl.tv out.json
"""
import json
import re
import sys

rfc = open(sys.argv[1]).read().splitlines()
spec = open(sys.argv[2]).read()
galois = open(sys.argv[3]).read().replace("\r", "").splitlines()
nacl = open(sys.argv[4]).read().replace("\r", "").splitlines()

RFC_URL = "https://www.rfc-editor.org/rfc/rfc8439.txt"
SPEC_URL = "https://cr.yp.to/snuffle/spec.pdf"
ESTREAM = ("ECRYPT eSTREAM submissions/salsa20/full/verified.test-vectors rev 210, 256-bit keys, "
           "via GaloisInc/saw-script examples/salsa20/tests/verified.test-vectors (identical to "
           "daviddesmet/NaCl.Core test/vectors/salsa20-256.64-verified.test-vectors)")


def find(text, start=0):
    for n in range(start, len(rfc)):
        if text in rfc[n]:
            return n
    raise SystemExit("missing " + text)


def dump_after(start, label):
    i = start
    while rfc[i].strip() != label:
        i += 1
    i += 1
    out = []
    while True:
        line = rfc[i]
        if re.match(r"^\s*\d{3}  ", line):
            out += line[7:54].split()
            i += 1
        elif line.strip() == "" or line.startswith("RFC 8439") or line.startswith("Nir & Langley"):
            i += 1
            if out and re.match(r"^\s*[A-Z]", rfc[i]) and not re.match(r"^\s*\d{3}  ", rfc[i]):
                break
        else:
            break
    return "".join(out), i


def colon_hex(start, label):
    """Bytes written as aa:bb:... after `label =` (may wrap over lines, may be in parentheses)."""
    i = find(label, start)
    text = ""
    while True:
        text += rfc[i]
        if text.rstrip().endswith(".") or text.rstrip().endswith(")"):
            break
        i += 1
    body = text.split("=", 1)[1]
    return "".join(re.findall(r"\b([0-9a-f]{2})\b", body))


def number_after(start, label):
    return re.search(r"= (\d+)", rfc[find(label, start)]).group(1)


vectors = []

s232 = find("2.3.2.  Test Vector for the ChaCha20 Block Function", 500)
block, _ = dump_after(s232, "Serialized Block:")
vectors.append({
    "id": "rfc8439-2.3.2", "group": "chacha20-keystream", "source": f"RFC 8439 §2.3.2, {RFC_URL}",
    "key": colon_hex(s232, "Key = "), "nonce": colon_hex(s232, "Nonce = "),
    "counter": number_after(s232, "Block Count ="), "keystream": block})

a1 = find("A.1.  The ChaCha20 Block Functions", 1000)
a2 = find("A.2.  ChaCha20 Encryption", a1)
pos = a1
for v in range(1, 6):
    pos = find(f"Test Vector #{v}:", pos)
    key, p = dump_after(pos, "Key:")
    nonce, p = dump_after(p, "Nonce:")
    counter = number_after(p, "Block Counter")
    ks, p = dump_after(p, "Keystream:")
    vectors.append({"id": f"rfc8439-A.1-{v}", "group": "chacha20-keystream",
                    "source": f"RFC 8439 Appendix A.1, test vector #{v}, {RFC_URL}",
                    "key": key, "nonce": nonce, "counter": counter, "keystream": ks})
    pos = p

s242 = find("2.4.2.  Example and Test Vector", s232)
pt, p = dump_after(s242, "Plaintext Sunscreen:")
ct, _ = dump_after(p, "Ciphertext Sunscreen:")
vectors.append({
    "id": "rfc8439-2.4.2", "group": "chacha20-encrypt", "source": f"RFC 8439 §2.4.2 (Sunscreen), {RFC_URL}",
    "key": colon_hex(s242, "Key = "), "nonce": colon_hex(s242, "Nonce = "),
    "counter": number_after(s242, "Initial Counter ="), "plaintext": pt, "ciphertext": ct})

pos = a2
for v in range(1, 4):
    pos = find(f"Test Vector #{v}:", pos)
    key, p = dump_after(pos, "Key:")
    nonce, p = dump_after(p, "Nonce:")
    counter = number_after(p, "Initial Block Counter")
    pt, p = dump_after(p, "Plaintext:")
    ct, p = dump_after(p, "Ciphertext:")
    vectors.append({"id": f"rfc8439-A.2-{v}", "group": "chacha20-encrypt",
                    "source": f"RFC 8439 Appendix A.2, test vector #{v}, {RFC_URL}",
                    "key": key, "nonce": nonce, "counter": counter, "plaintext": pt, "ciphertext": ct})
    pos = p

# Salsa20 spec §8 (hash function) examples; the 1 000 000-fold iteration is left out.
sec8 = spec[spec.index("8    The Salsa20 hash function"):spec.index("9     The Salsa20 expansion")]
sec8 = sec8[sec8.index("Examples"):]
lists = [[int(x) for x in re.findall(r"\d+", g)] for g in re.findall(r"\(([\d,\s]+)\)", sec8)]
assert all(len(x) == 64 for x in lists) and len(lists) == 8
for n in range(3):
    vectors.append({"id": f"salsa20-spec-8-{n + 1}", "group": "salsa20-hash",
                    "source": f"Salsa20 specification §8, example {n + 1}, {SPEC_URL}",
                    "input": bytes(lists[2 * n]).hex(), "output": bytes(lists[2 * n + 1]).hex()})

# Spec §9, 32-byte key: the input list carries sigma, k0, n, k1; §10 splits n into nonce and counter.
sec9 = spec[spec.index("9     The Salsa20 expansion"):spec.index("10    The Salsa20 encryption")]
sec9 = re.split(r"\n\s*and\s*\n", sec9[sec9.index("Examples"):])[0]
inp, out = [[int(x) for x in re.findall(r"\d+", g)] for g in re.findall(r"\(([\d,\s]+)\)", sec9)]
assert len(inp) == 64 and len(out) == 64
vectors.append({
    "id": "salsa20-spec-9", "group": "salsa20-keystream",
    "source": f"Salsa20 specification §9 (32-byte key example), nonce and counter split per §10, {SPEC_URL}",
    "key": bytes(inp[4:20] + inp[44:60]).hex(), "nonce": bytes(inp[24:32]).hex(),
    "counter": str(int.from_bytes(bytes(inp[32:40]), "little")), "keystream": bytes(out).hex()})


def estream_vectors(lines, wanted):
    start = next(i for i, line in enumerate(lines) if line.strip() == "Key size: 256 bits")
    found = {}
    i = start
    while i < len(lines):
        name = lines[i].strip()
        if name in wanted:
            fields = []
            i += 1
            while i < len(lines) and lines[i].strip():
                m = re.match(r"^\s*([^=]+?) = ([0-9A-F]+)\s*$", lines[i])
                if m:
                    fields.append([m.group(1), m.group(2)])
                else:
                    fields[-1][1] += lines[i].strip()
                i += 1
            found[name] = fields
        i += 1
    return found


wanted = ["Set 1, vector#  0:", "Set 1, vector#  9:", "Set 2, vector#  0:", "Set 3, vector#  0:",
          "Set 4, vector#  0:", "Set 5, vector#  0:", "Set 6, vector#  0:", "Set 6, vector#  1:"]
g = estream_vectors(galois, set(wanted))
n = estream_vectors(nacl, set(wanted))
assert g == n and len(g) == 8, "mirrors differ"
for name in wanted:
    fields = dict(g[name])
    vector = {"id": "estream-" + re.sub(r"[^0-9]+", "-", name).strip("-"), "group": "salsa20-estream",
              "source": f"{name.rstrip(':')} — {ESTREAM}", "key": fields["key"].lower(), "iv": fields["IV"].lower()}
    end = 0
    for label, value in g[name]:
        m = re.match(r"stream\[(\d+)\.\.(\d+)\]", label)
        if m:
            vector[f"stream@{m.group(1)}"] = value.lower()
            end = max(end, int(m.group(2)) + 1)
    vector["length"] = str(end)
    vector["xor-digest"] = fields["xor-digest"].lower()
    vectors.append(vector)

vectors.append({
    "id": "kdbx-inner-salsa20-nonce", "group": "kdbx-inner-salsa20-nonce",
    "source": "KDBX File Format Specification, Inner encryption, https://keepass.info/help/kb/kdbx.html "
              "(docs/specs/README.md §1.2)",
    "nonce": "e830094b97205d2a"})

header = {
    "description": "ChaCha20 (RFC 8439) and Salsa20/20 test vectors for LOT-004; hex strings, counters in decimal",
    "rfc8439": RFC_URL,
    "salsa20": SPEC_URL + " (D. J. Bernstein, 2005-04-27)",
    "estream": ESTREAM + "; ecrypt.eu.org was unreachable from the session (2026-12-02)",
    "licences": "Mirrors: GaloisInc/saw-script BSD-3-Clause (Galois, Inc.), daviddesmet/NaCl.Core MIT "
                "(David De Smet), from their LICENSE files on 2026-12-02. Only the ECRYPT eSTREAM test data "
                "(keys, IVs, keystream bytes, xor-digests) was taken, no code.",
    "xor-digest": "XOR of every 64-byte block of the stream; not defined in the file, matches all vectors here",
}
json.dump([dict(id="provenance", group="header", source=SPEC_URL + " ; " + RFC_URL, **header)] + vectors, open(sys.argv[5], "w"), indent=2, ensure_ascii=False)
open(sys.argv[5], "a").write("\n")
print(len(vectors), "vectors")
