# LOT-011: Reference fixtures from real KeePass apps

- **Module / layer:** engine (test fixtures)
- **Model:** kadbix.mac.opus (author, Mac session) → another model for the adversarial review
- **Difficulty:** medium
- **Issue:** #20  ·  **Depends on:** LOT-008, LOT-009, LOT-010 (merged)

## Summary
Every decoder must be checked against files real KeePass apps wrote (lesson K12), for every cipher × KDF × version
pair, so that spec gaps G14–G20 and the round-trip gate (LOT-015) rest on black-box evidence.

## Sources
- KeePassXC 2.7.10 run as a black box (ADR 0002 §1): `Fixtures/keepassxc-2.7.10/MANIFEST.md` (method, observations).
- KDF and cipher UUIDs: docs/specs/README.md §1.2; Twofish UUID: G14.

## Behaviour
20 KeePassXC-written files (KDBX 4.0 and 4.1 × Argon2d, Argon2id, AES-KDF × AES-256, ChaCha20, Twofish; an XML v2
key file; a 2.5 MiB attachment), expected values from keepassxc-cli in `Fixtures/vectors/keepassxc-2.7.10.json`.

## Intended differences
keepassxc-cli cannot choose cipher, KDF or format and the GUI was not driven: seeds with the wanted settings are
made by pykeepass, then re-written whole by KeePassXC (`db-edit -p`). KDF costs and the inner stream are inherited
from the seeds, not KeePassXC's own choices.

## Data and compatibility
None (test data only).

## Tests
`KeePassXCFixtureTests`: SHA-256, outer header (version, cipher UUID, compression, KDF and cost), tree and titles,
4.1 features (group tags, QualityCheck, named custom icon), attachment bytes. Twofish files: `withKnownIssue` until #64.
Seen red by corrupting expected values in the vectors file.

## Pending
- KeePass 2.62 files (authoritative writer): owner checklist on #20.
- KeePassXC's own defaults (GUI) for a new database: not covered.
- Twofish open: #64.

## Lessons
- keepassxc-cli 2.7.10 `attachment-export --stdout` writes binary as text (U+FFFD): export to a file.
- keepassxc-cli prints in the system language with non-breaking spaces: parse labels language-neutrally.
