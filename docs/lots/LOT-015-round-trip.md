# LOT-015: Round-trip gate with KeePassXC and KeePass

- **Module / layer:** engine (tests, fixtures, tooling); no engine code changed
- **Model:** Claude Opus 5.6 (kadbix.mac.lot.015) → Claude Fable 5.2
- **Difficulty:** medium
- **Issue:** #24  ·  **Depends on:** LOT-013 (#22, closed), LOT-011 (#20: its fixtures are in `develop`)

## Summary
As an owner of a vault, I can edit it in Kadbix, then in KeePassXC or KeePass, and back, and nothing is lost. The gate
proves it with the real apps, and fixed files keep it proven in every run of the engine suite.

## Sources
- KeePassXC 2.7.10 (`keepassxc-cli`) as a black box (ADR 0002 §1). No source read.
- KeePass 2.62: official zip, KeePassLib's public API through our own program (as LOT-011). Prepared, not run.
- Element names: KDBX_XML.xsd (docs/specs/README.md §3). XML line ends: XML 1.0 §2.11.

## Behaviour
`Fixtures/roundtrip/gate.py keepassxc <empty folder>`:

| Step | Who | Check |
|---|---|---|
| 1 | Kadbix writes 66 vaults | 60: KDBX 4.0 and 4.1 × Argon2d, Argon2id, AES-KDF × AES-256, ChaCha20 × 5 key types; 5 special ones; 1 probe |
| 2 | KeePassXC opens and exports them | every record equal to Kadbix's model; every current attachment byte for byte |
| 3 | KeePassXC edits and saves a copy | its edits are there; what it did not edit is unchanged, history attachments and place in the tree included |
| 4 | Kadbix opens the copy | same records as KeePassXC's own export |
| 5 | Kadbix edits, moves and saves it, KeePassXC opens it | same records again |

- The two sides are compared as flat records made by two readers written apart: `RoundTripRecords.swift` on the model,
  `records.py` (Python's XML parser) on the other app's export.
- The scenario (`RoundTripScenario.swift`) starts from a file KeePass 2.62 wrote and uses the public edit API: draft
  edits, history and its removal, group edits, custom icon, attachments (one replaced, one empty, one shared), custom and
  protected fields, one-time codes in three conventions, tags, expiry, auto-type, colours, custom data, moves, delete,
  restore, delete for good, emptied bin; non-ASCII text, white space, empty values.
- Key types: password; password + XML key file; XML key file alone; password + raw key file; empty password + XML key file.
- Special vaults: `minimal` (every optional element absent), `unknown` (elements and header fields no schema knows),
  `edge` (control characters, composed and decomposed letters, 11 000-character value), `large` (2.5 MiB attachment),
  `upgrade31` (a KeePassXC 2.7.6 KDBX 3.1 file saved as 4.x).
- KeePassXC's edits: group and entry added, entry edited, moved, deleted to the bin, deleted for good, group deleted,
  attachment added and removed.
- A difference that `ACCEPTED` (gate.py) does not name fails the gate.

## Intended differences
None is a loss caused by Kadbix.

| Difference | Who | Why it is accepted |
|---|---|---|
| Absent elements show with a default (icon 0 or 48, `UsageCount` 0, times "now"…) | KeePassXC | the element is optional (KDBX-NOTES G30) |
| `IconID` becomes 0 on an object with a custom icon | KeePassXC | the custom icon is the one shown |
| A 4.0 file comes back as 4.1 | KeePassXC | it puts a time on vault custom data (4.1) |
| Its own custom data (`_LAST_MODIFIED`, `KPXC_…`) | KeePassXC | its bookkeeping; Kadbix keeps it |
| Unknown elements and header fields dropped at its save | KeePassXC | KDBX-NOTES G4; Kadbix keeps them |
| `\r\n` becomes `\n` in unprotected text at its save | KeePassXC | KDBX-NOTES G32; Kadbix keeps it |
| Protected values unreadable after an unknown protected element | KeePassXC | KDBX-NOTES G10; no fixture of ours has one |

Seen on an edit: both apps add the earlier state to the history and set `LastModificationTime`. KeePassXC also sets
`LastAccessTime`, and treats a move as an edit (history item, `LastModificationTime`); Kadbix's move sets
`LocationChanged` and `PreviousParentGroup` only. For LOT-016 (merge) to know.

KeePassXC 2.7.10 sometimes refuses to save a ChaCha20 file ("cannot process data of size 0"); the file is left as it was
and the same command then works. Not caused by Kadbix: 2 refusals in 2 000 saves of `keepassxc-2.7.10/kdbx41-argon2id-chacha20`,
which Kadbix never wrote. The gate retries, and says so.

## Data and compatibility
None (test data only).

## Tests
- `RoundTripFixtureTests` (every run, Linux and macOS, no other app): on 20 fixed files, `k-…` written by Kadbix and
  read by KeePassXC, `x-…` saved by KeePassXC. Kadbix still reads both; today's writer gives the same records **and the
  same XML** as the file KeePassXC accepted; an edit of an `x-…` file changes that entry only.
- `RoundTripExchangeTests`: Kadbix's side of the live gate, off without `KADBIX_ROUNDTRIP_DIR`.
- After a change of the reader, the writer or the edits that turns the first suite red: run the gate, then `--update`.

## Pending
- **KeePass 2.62** (#24): `KEEPASS_DIR=… gate.py keepass <empty folder>` on Linux with Mono. `exchange.cs.txt` was
  written without a compiler: expect small corrections. `ACCEPTED` was written for KeePassXC: classify what is new.
  Questions left there: absent empty elements (G30), keys that differ only in case (G31), what KeePass's editor writes
  on an edit.
- KeePassXC's window (its entry editor, its merge) and Twofish (#64) are not driven.
- Attachments and unknown elements enter the scenario through `@testable`: the public API cannot create them yet.

## Lessons
- The XML export of KeePassXC is not what it saves: it gives every attachment `Ref="0"`, drops control characters and
  writes carriage returns as they are. Compare its saves too, not only its exports.
