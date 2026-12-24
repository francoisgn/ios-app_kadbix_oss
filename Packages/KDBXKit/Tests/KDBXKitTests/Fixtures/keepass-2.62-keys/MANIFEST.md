# Field names KeePass 2.62 takes as one

Evidence for KDBX-NOTES G31 (#340), made on 2026-12-24 with the official KeePass 2.62 of `../keepass-2.62/MANIFEST.md`
(zip SHA-256 checked) on Mono 6.8.0.105, as a black box (ADR 0002 §1). Synthetic names, no vault, no secret.

| File | What |
|---|---|
| `pairs.tsv` | Pairs of names: the fields KeePass keeps of the two, and whether Kadbix's editor refuses the pair. `EqualKeyTests` checks the last column |
| `names.py` | The input of `sweep` |
| `probe.cs.txt` | Our program on KeePassLib's public API: `pairs` checks the KeePass column, `sweep` looks for pairs nobody listed |

- `pairs` gives the same result with the locales `C`, `de_DE` and `tr_TR`.
- `sweep` was run on the names of `names.py` (Python 3 with Unicode 15.1): 98 692 names, every assigned character up to
  U+1FFFF and its normal forms, and every one, two and some three-character ASCII text. KeePass on Mono merged 42 354 of
  them with an earlier one, most because it ignores or confuses characters of scripts and Unicode versions it seems to
  have no data for (`ș`, many Arabic letters, emoji). Other merges depend on the locale (with `tr_TR`, `ç` and `Ç`).
  Kadbix does not follow it there.
- Limit of `sweep`: all names go to one entry, and what KeePass takes as equal is not transitive, so the earlier name
  it reports depends on the order and a merge can be missed. It only finds candidates; `pairs` is the proof.
- Not checked: .NET on Windows.
