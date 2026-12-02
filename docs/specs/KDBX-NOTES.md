# KDBX implementation notes: gaps and decisions

Where the official specification ([README.md](README.md)) is silent or ambiguous, the decision is recorded here
with its reason and how it was established (ADR 0002: forum question, black-box observation, two-person prose).
Each row has an issue labelled `spec-gap`. Code cites the row (`KDBX-NOTES G3`).

Dirty-room facts (ADR 0007) are in [derived/KEEFORGE-132966f.md](derived/KEEFORGE-132966f.md): status `derived` means
the fact is written down but not yet confirmed black-box on a KeePass 2.62 file; a clean-room lot may write the
failing test from it, and the row becomes `decided` when the KeePass-made fixture passes.

| # | Gap | Decision | How established | Status |
|---|---|---|---|---|
| G1 | KDBX 3.1 has no specification page (kdbx_3.1.html is 404); kdbx_4.html gives only the deltas (README §1.8) | Read-only support, after 4.x; the facts of README §1.8 plus black-box observation of files written by KeePass 2.62 for the rest (hashed block layout, stream start bytes) | spec delta + black-box | derived |
| G2 | AES-KDF algorithm not described (only parameters S, R) | Ask on the KeePass forum for a prose statement; meanwhile black-box: derive with candidate algorithm, check it opens KeePass-made files. Implemented from the prose fact of derived/KEEFORGE-132966f.md §G2 (`aesKDF(key:seed:rounds:)`, LOT-003), self-consistency tested; black-box pending LOT-008 | forum + black-box | derived (implemented, black-box pending LOT-008) |
| G3 | XML key file v2.0 layout and `Hash` rule have no prose spec | Ask on the forum; black-box on key files made by KeePass; until settled: 32-byte, 64-hex and hashed key files only | forum + black-box | derived |
| G4 | Unknown XML elements/attributes, unknown header IDs, unknown variant-dictionary items, public custom data | **Preserve all of them** on round trip, byte-exact where possible; a higher minor version opens with a notice | decision (data-loss rule, AGENTS.md §0) | decided |
| G5 | Outer header field order | Write in ascending ID order, end marker last; read in any order | decision | decided |
| G6 | Binary pool deduplication | Deduplicate identical content with identical flags; keep unreferenced binaries on round trip | decision | decided |
| G7 | ChaCha20 outer cipher initial block counter | Black-box on KeePass-made files | black-box | derived |
| G8 | Which version to write | Write 4.0 unless a 4.1 feature is present (KeePass behaviour, kdbx_4.1.html); never downgrade a file opened as 4.1 | spec (kdbx_4.1.html) | decided |
| G9 | ISO text timestamps in KDBX 4 | Accept on read, write Base64 Int64 | decision (tolerant reader) | decided |
| G10 | Protected values order and set | Document order; protected = `Protected="True"` attributes, per the XSD | spec (XSD) to confirm in LOT-006 | derived |
| G11 | TOTP attributes (`TimeOtp-*`, KeePassXC `otp`, legacy `TOTP Seed`) | Read all three; write back the form the entry already uses; new entries: decision pending (`status: needs-decision`) | decision | derived |
| G12 | Passkey attributes (KeePassXC `KPEX_PASSKEY_*`, de facto) | Read and preserve; write in the same convention after black-box check with KeePassXC | black-box | derived |
| G13 | Argon2 `M` in bytes vs RFC 9106 in KiB | Convert `M / 1024`; refuse non-multiples of 1024 with a clear error (`Argon2Error.memoryNotMultipleOfKiB`, LOT-005) | spec (kdbx.html) | decided |
| G14 | Twofish is not a built-in KeePass cipher (plugin), but KeePassXC writes it | Read-only, low priority (LOT-019), never offered when creating a database | spec (kdbx.html) | decided |
| G15 | Duplicate outer header IDs and duplicate variant-dictionary keys (spec silent) | Refuse a duplicate of a field read typed and a duplicate dictionary key, keys compared by UTF-8 bytes (ambiguous value); unknown header IDs and the 3.1 comment (ID 1) may repeat and are all kept (G4); these strict choices and the refused Bool other than 0/1 are a compatibility risk, retested on KeePass 2.62 files in LOT-008 | decision (unambiguous reading, LOT-002) | decided |
| G16 | Argon2 inputs KDBX allows but RFC 9106 does not describe: version 0x10 (RFC 9106 §3.1: "MUST be 0x13"), and `M` below 8 KiB per lane (kdbx.html allows 8192 bytes with any `P`; RFC 9106 §3.1 requires m ≥ 8p) | 0x10 = v1.0: later passes overwrite blocks instead of XORing into them (Argon2 specification v1.3, 2017-03-24, Appendix C.1), otherwise identical; m < 8p refused (`Argon2Error.memoryBelowLaneMinimum`). LOT-008: check black-box that KeePass 2.62 and KeePassXC never write it (lesson K9) | spec (Argon2 v1.3 specification) + black-box (`argon2` CLI vectors, Tests/KDBXKitTests/Fixtures/argon2-cli; the CLI also refuses m < 8p) | decided (KeePass check pending LOT-008, #57) |
