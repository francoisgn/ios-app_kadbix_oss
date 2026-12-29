# What KeePass 2.62 makes of the merge tests' pairs (black box, LOT-016)

Made on 2026-12-26 in a Linux cloud session (Ubuntu 24.04, Mono 6.8.0.105) by `KEEPASS_DIR=<unpacked zip> merge.sh <empty
folder>`, with the official KeePass 2.62 of `../keepass-2.62/MANIFEST.md`, whose SHA-256 was checked. Synthetic data, throwaway
password `kadbix-fixture-1`. No KeePass binary is committed.

| File | What |
|---|---|
| `expected.json` | for each pair of `MergeKeePassTests.cases`, KeePass's result as `MergeKeePassTests.text` prints it |
| `password.txt` | the throwaway password, without a line break |
| `merge.cs.txt` | our program on KeePassLib's public API: `PwDatabase.MergeIn` with `PwMergeMethod.Synchronize` |
| `merge.sh` | Kadbix writes the pairs, KeePass merges and saves them, Kadbix reads the results |

In the text: `[number name]` a group, `number title` an entry, `m` last modification and `l` location changed in hours after
2026-01-01 00:00 UTC, the history in parentheses, then the deleted objects.

Differences between KeePass and Kadbix, with their reasons:
[docs/lots/LOT-016-merge-engine.md](../../../../../../docs/lots/LOT-016-merge-engine.md).
