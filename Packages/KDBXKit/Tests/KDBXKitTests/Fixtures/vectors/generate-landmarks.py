"""Rewrites the "landmarks" records of generator.json (this folder): for a set of character groups, the shortest
length whose entropy reaches each of ANSSI's 65 / 85 / 100 bits (guide ANSSI-PG-078 v2.0, table 3, #135).
Computed independently of Kadbix: the exact count of strings holding each chosen group at least once, by
inclusion-exclusion over Python big integers, compared with 2**bits (no floating point). The other records of the
file are kept as they are.

Group sizes: uppercase 26, lowercase 26, digits 10, symbols 32 (the printable ASCII punctuation); with look-alikes
excluded (0 O o 1 l I |): 24, 24, 8, 31.

usage: python3 -I generate-landmarks.py generator.json
"""
import json
import sys
from itertools import combinations

SIZES = {"uppercase": 26, "lowercase": 26, "digits": 10, "symbols": 32}
SIZES_NO_LOOK_ALIKES = {"uppercase": 24, "lowercase": 24, "digits": 8, "symbols": 31}
LEVELS = {"fair": 65, "strong": 85, "veryStrong": 100}
LENGTHS = range(4, 129)  # RandomPasswordOptions.lengthRange
SOURCE = (
    "shortest length whose entropy reaches 65 / 85 / 100 bits (ANSSI-PG-078 v2.0, table 3); exact big-integer "
    "inclusion-exclusion outside KDBXKit, generate-landmarks.py (this folder)"
)
CASES = [
    ("landmarks-all", ["uppercase", "lowercase", "digits", "symbols"], False),
    ("landmarks-alnum", ["uppercase", "lowercase", "digits"], False),
    ("landmarks-lowercase", ["lowercase"], False),
    ("landmarks-digits", ["digits"], False),
    # 32 symbols, 5 bits each: 13 / 17 / 20 characters give exactly 65 / 85 / 100 bits (pins >= against >).
    ("landmarks-symbols", ["symbols"], False),
    # Look-alikes excluded: each case's landmarks differ from the same groups with every character.
    ("landmarks-alnum-no-look-alikes", ["uppercase", "lowercase", "digits"], True),
    ("landmarks-digits-no-look-alikes", ["digits"], True),
]


def count(sizes, length):
    """Strings of `length` over the union of disjoint groups of `sizes` that hold every group at least once."""
    total = sum(sizes)
    return sum(
        (-1) ** k * (total - sum(subset)) ** length
        for k in range(len(sizes) + 1)
        for subset in combinations(sizes, k)
    )


def shortest(sizes, bits):
    """The first length whose count reaches 2**bits, at least one character per group."""
    return next(n for n in LENGTHS if n >= len(sizes) and count(sizes, n) >= 2**bits)


def record(case_id, groups, exclude):
    table = SIZES_NO_LOOK_ALIKES if exclude else SIZES
    sizes = [table[group] for group in groups]
    entry = {
        "id": case_id,
        "group": "landmarks",
        "source": SOURCE,
        "groups": ",".join(groups),
        "excludeLookAlikes": "true" if exclude else "false",
    }
    entry.update({level: str(shortest(sizes, bits)) for level, bits in LEVELS.items()})
    return entry


def main(path):
    with open(path, encoding="utf-8") as source:
        records = json.load(source)
    kept = [entry for entry in records if entry["group"] != "landmarks"]
    kept += [record(*case) for case in CASES]
    with open(path, "w", encoding="utf-8") as out:
        json.dump(kept, out, indent=1, ensure_ascii=False)
        out.write("\n")


if __name__ == "__main__":
    main(sys.argv[1])
