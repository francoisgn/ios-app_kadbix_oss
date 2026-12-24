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
| 1 | Kadbix writes 67 vaults | 60: KDBX 4.0 and 4.1 × Argon2d, Argon2id, AES-KDF × AES-256, ChaCha20 × 5 ways to unlock; 6 special ones; 1 probe. Each is read back by Kadbix with the records of the model it saved |
| 2 | KeePassXC opens and exports them | every record equal to Kadbix's model; every current attachment byte for byte |
| 3 | KeePassXC edits and saves a copy | its edits are there; what it did not edit is unchanged: place in the tree, history and its attachments, deleted objects, recycle bin settings, last access times. The first new history item is the entry as it was; a later one has attachments of the entry only |
| 4 | Kadbix opens the copy | same records as KeePassXC's own export |
| 5 | Kadbix edits, moves and saves it, KeePassXC opens it | same records again |
| 6 | KeePassXC saves a copy of that, Kadbix opens it | nothing changed but KeePassXC's one edit, history attachments included |

- The two sides are compared as flat records made by two readers written apart: `RoundTripRecords.swift` on the model,
  `records.py` (Python's XML parser) on the other app's export. They hold every element of the schema, the order of
  fields, attachments and custom data, the memory protection flag of attachments, contents nothing refers to, and
  unknown content wherever the model keeps it. KeePassXC sets every flag and drops what is unknown or unreferenced, so what
  Kadbix writes there is checked by its own read-back only (step 1, and the fixed files).
- The scenario (`RoundTripScenario.swift`) starts from a file KeePass 2.62 wrote and uses the public edit API: draft
  edits, history and its removal, group edits, custom icon, attachments (one replaced, one empty, one shared), custom and
  protected fields, one-time codes in three conventions, tags, expiry, auto-type, colours, custom data, moves, delete,
  restore, delete for good, emptied bin; non-ASCII text, white space, empty values.
- Ways to unlock: password; password + XML key file; XML key file alone; password + raw key file; empty password + XML key
  file; on one special vault, a non-ASCII password.
- Special vaults: `minimal` (every optional element absent), `unknown` (elements and header fields no schema knows),
  `edge` (control characters, composed and decomposed letters in keys and values, 11 000-character value), `large`
  (1.2 MB attachment, two HMAC blocks), `upgrade31` (a KeePassXC 2.7.6 KDBX 3.1 file saved as 4.x), `settings` (every
  setting of the vault and of a group away from its default, another Argon2 cost, no compression, field references).
- KeePassXC's edits, on every vault: group and entry added, entry edited and moved, attachment added, an entry and a group
  deleted to the bin then for good; where the scenario ran, also an attachment removed and an entry deleted for good from
  Kadbix's bin.
- A difference fails the gate unless a rule (`KEEPASSXC` in gate.py) accepts it. A rule names its steps and its direction:
  what only a save of KeePassXC can change is accepted after its save only, and nothing may be missing on Kadbix's side
  once KeePassXC has written the file (steps 4 to 6).

## Intended differences
None is a loss caused by Kadbix. "Read": seen when KeePassXC opens Kadbix's file (step 2). "Save": in the file it saves (step 3).

| Difference | Seen | Why it is accepted |
|---|---|---|
| Absent elements get a default (icon 0 or 48, `UsageCount` 0, times "now", empty standard fields…) | read, save | the element is optional (KDBX-NOTES G30) |
| `IconID` becomes 0 on an object with a custom icon | read, save | the custom icon is the one shown |
| Fields and attachments sorted by key; custom data in an order that changes each time | read, save | the order carries no meaning in the schema |
| Unknown elements dropped | read, save | KDBX-NOTES G4; Kadbix keeps them |
| `MasterKeyChangeForceOnce` dropped | read, save | the vault no longer asks once for a new key; Kadbix keeps it |
| A standard field stored in clear is protected when `Meta/MemoryProtection` says so | read, save | more protection, same text (KDBX-NOTES G26) |
| Its own custom data (`_LAST_MODIFIED`, `KPXC_…`), and a time on vault custom data | read, save | its bookkeeping; Kadbix keeps it |
| A 4.0 file comes back as 4.1 | save | that time is a 4.1 feature |
| `\r\n` becomes `\n` in unprotected text | save | KDBX-NOTES G32; Kadbix keeps it |
| Unknown header fields, and attachment contents nothing refers to, dropped | save | KDBX-NOTES G4, G6; Kadbix keeps them |
| Every attachment marked as protected in memory | save | a hint for memory, same bytes |

Not in the table because no real vault of ours has it: after a protected element it does not know, KeePassXC reads the
protected values that follow wrong, and saves them wrong (KDBX-NOTES G10; the gate reports it as "probe").

History limits are the vault's: over `HistoryMaxSize` (6 MiB by default), KeePassXC and Kadbix both remove the oldest items
of an entry, large attachments counted.

Seen on an edit: both apps add the earlier state to the history and set `LastModificationTime`. KeePassXC also sets
`LastAccessTime`, and treats a move as an edit (history item, `LastModificationTime`); Kadbix's move sets
`LocationChanged` and `PreviousParentGroup` only. For LOT-016 (merge) to know.

KeePassXC 2.7.10 rarely refuses to save a ChaCha20 file ("cannot process data of size 0", in the application's language);
the file is left as it was and the same command then works. Not caused by Kadbix: 2 refusals in 2 000 saves of
`keepassxc-2.7.10/kdbx41-argon2id-chacha20`, which Kadbix never wrote; of `k-kdbx40-aeskdf-chacha20-pw`, which it wrote,
0 in 2 000 (author) and 1 in 2 000 (reviewer). The gate retries that refusal only, and says so.

## Data and compatibility
None (test data only).

## Tests
- `RoundTripFixtureTests` (every run, Linux and macOS, no other app): on 22 fixed files, `k-…` written by Kadbix and
  read by KeePassXC, `x-…` saved by KeePassXC. Kadbix still reads both; today's writer gives the same records **and the
  same XML** as the file KeePassXC accepted; an edit of an `x-…` file changes that entry only.
- `RoundTripExchangeTests`: Kadbix's side of the live gate, off without `KADBIX_ROUNDTRIP_DIR`.
- After a change of the reader, the writer or the edits that turns the first suite red: run the gate; `--update` only if the
  change was wanted. The gate reads each file back before the other app sees it, so a loss in the writer stops it there.

## Pending
- **KeePass 2.62** (#24): `KEEPASS_DIR=… gate.py keepass <empty folder>` on Linux with Mono. `exchange.cs.txt` was
  written without a compiler: expect corrections; its header lists the calls to check. It has no accepted difference:
  each kind is printed, to be classified. Questions left there: absent empty elements (G30), keys that differ only in case
  (G31), unknown content. What KeePass's own windows write on an edit cannot be seen through KeePassLib.
- KeePassXC's window (its entry editor, its settings, its merge) and Twofish (#64) are not driven.
- Attachments and unknown elements enter the scenario through `@testable`: the public API cannot create them yet.

## Lessons
- The XML export of KeePassXC is not what it saves: it gives every attachment `Ref="0"`, drops control characters and
  writes carriage returns as they are. Compare its saves too, not only its exports.
- An accepted difference names its step and its direction, or it also excuses our own loss (review of #332, F1).
- A mutation that stays green shows what the scenario never does: no save had renumbered the attachments until one asked.
