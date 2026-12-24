# LOT-011: Reference fixtures from real KeePass apps

- **Module / layer:** engine (test fixtures)
- **Model:** kadbix.mac.opus (KeePassXC part, Mac session), kadbix.orc.lot.011b (KeePass 2.62 part, cloud session) → another model for the adversarial review
- **Difficulty:** medium
- **Issue:** #20  ·  **Depends on:** LOT-008, LOT-009, LOT-010 (merged)

## Summary
Every decoder must be checked against files real KeePass apps wrote (lesson K12), for every cipher × KDF × version
pair, so that spec gaps G14–G20 and the round-trip gate (LOT-015) rest on black-box evidence.

## Sources
- KeePassXC 2.7.10 run as a black box (ADR 0002 §1): `Fixtures/keepassxc-2.7.10/MANIFEST.md` (method, observations).
- KeePass 2.62 (official zip, SHA-256 checked against keepass.info/integrity.html) on Mono, its public KeePassLib API
  called by our own program (`Fixtures/keepass-2.62/generate.cs.txt`), black box: `Fixtures/keepass-2.62/MANIFEST.md`.
- KDF and cipher UUIDs: docs/specs/README.md §1.2; Twofish UUID: G14.

## Behaviour
20 KeePassXC-written files (KDBX 4.0 and 4.1 × Argon2d, Argon2id, AES-KDF × AES-256, ChaCha20, Twofish; an XML v2
key file; a 2.5 MiB attachment), expected values from keepassxc-cli in `Fixtures/vectors/keepassxc-2.7.10.json`.
19 KeePass 2.62-written files (KDBX 4.0 and 4.1 × Argon2d, Argon2id, AES-KDF × AES-256, ChaCha20; an XML v2 key
file made by KeePass; a 3 MiB attachment; Argon2 8 KiB/p=1, 16 KiB/p=2, 8 KiB/p=2 and version 0x10; KeePassLib's
defaults), expected values from KeePass re-opening each file and its XML export in `Fixtures/vectors/keepass-2.62.json`,
with the content records (every field and its protection, tags, `note.txt`, history) the same in every file.

## Intended differences
keepassxc-cli cannot choose cipher, KDF or format and the GUI was not driven: seeds with the wanted settings are
made by pykeepass, then re-written whole by KeePassXC (`db-edit -p`). KDF costs and the inner stream are inherited
from the seeds, not KeePassXC's own choices.

## Data and compatibility
None (test data only).

## Tests
`ReferenceFixtureTests` (both writers, one suite): SHA-256, outer header (version, cipher UUID, compression, KDF and
cost, Argon2 P and V for KeePass), tree and titles, 4.1 features (group tags, QualityCheck, named custom icon),
attachment bytes; for KeePass 2.62 also every content record (field values byte for byte with protection, tags,
`note.txt`, history, via `DatabaseFixtureTests`' shared checks) and the inner stream ID decrypted independently.
Twofish files: `withKnownIssue` until #64; the Argon2 m < 8p file: the typed refusal of G16 until LOT-005b implemented the #57 decision (accept as KeePass does); it now opens like the others.
Seen red without the KeePass vectors file and by corrupting expected values in it.

## Pending
- KeePass 2.62: KDBX 3.1 (2.62 never writes it), the application's GUI defaults and its OTP dialog's fields (not
  driven), Twofish (plugin). Argon2 m < 8p, which KeePass writes and opens: decided on #57 (accept as KeePass), implemented in LOT-005b.
- KeePassXC's own defaults (GUI) for a new database: not covered.
- Twofish open: #64.

## Lessons
- keepassxc-cli 2.7.10 `attachment-export --stdout` writes binary as text (U+FFFD): export to a file.
- keepassxc-cli prints in the system language with non-breaking spaces: parse labels language-neutrally.
- KeePass 2.62 is usable headless on Linux through Mono for library calls (no X display needed for `PwDatabase`).
- KeePass 2.62 writes no KDBX 3.1 file any more, even with AES-KDF + AES: 3.1 samples must come from old files.
