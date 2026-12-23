# Fixtures of the round-trip gate (LOT-015)

Made on 2026-12-23 on macOS 27.2 by `gate.py keepassxc <empty folder> --update`: Kadbix's engine and KeePassXC 2.7.10
(`keepassxc-cli`), each a black box to the other (ADR 0002 §1). **Synthetic data, throwaway credentials.** Password:
`kadbix-fixture-1`; key files: `../keepass-2.62/kdbx40-argon2d-aes-keyfile.keyx`,
`../pykeepass/kdbx40-argon2d-chacha20-keyfile.key`. What the gate does and accepts:
[docs/lots/LOT-015-round-trip.md](../../../../../../docs/lots/LOT-015-round-trip.md).

| File | What |
|---|---|
| `k-<name>.kdbx` | written by Kadbix (`RoundTripScenario` on `../keepass-2.62/<seed>.kdbx`, or a special vault) |
| `k-<name>.json` | the records of Kadbix's model, which KeePassXC's export of the file equals but for the accepted differences |
| `x-<name>.kdbx` | the same file edited and saved by KeePassXC |
| `x-<name>.json` | the records Kadbix reads in it, equal to those of KeePassXC's own export (`records.py`) but for the accepted differences |
| `names.txt` | the names, read by the tests and by `gate.py --update` |
| `gate.py`, `records.py` | the live gate and its reader of XML exports |
| `exchange.cs.txt` | the KeePass 2.62 side: our program on KeePassLib's public API, **not run yet** (#24) |

`<name>` ends with the key: `pw` password, `pwkeyx` password + XML key file, `keyx` XML key file alone, `pwraw` password +
raw key file, `emptykeyx` empty password + XML key file, `unipw` a non-ASCII password (`RoundTripCase.KeyType`).

KeePassXC writes in its application's language: the bin it makes ("Corbeille") and the date of `_LAST_MODIFIED` are in
French here. Every file changes at each `--update` (salts, times, UUIDs of what KeePassXC adds).

Tests: `RoundTripFixtureTests` (reads, writer, edits), no other app needed.
