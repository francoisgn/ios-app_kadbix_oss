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
| G3 | XML key file v2.0 layout and `Hash` rule have no prose spec | Ask on the forum; black-box on key files made by KeePass. Implemented (LOT-007, `KeyFile`) from derived/KEEFORGE-132966f.md §G3 and keys.html: XML tried first, then exactly 32 bytes, exactly 64 `0-9a-fA-F` (a trailing line break makes it hashed), else SHA-256 of the file. Choices: XML is tried only on UTF-8 (optional BOM) starting with `<`; a DTD is never parsed: refused (`dtdNotAllowed`) when the document has a `KeyFile` element, otherwise hashed; a root other than `KeyFile`, or a parse error before any root element (truncated prolog), is an arbitrary file (hashed); whitespace around `Meta/Version` is ignored; under a `KeyFile` root everything is strict and a typed error, never hashed (K13): malformed XML, `Meta/Version` missing, repeated or not `1.x`/`2.x` (digits), `Key/Data` missing or repeated, v1 not strict Base64 of 32 bytes, v2 not 64 hex digits once whitespace is removed, `Hash` absent, not 8 hex digits, or not the first 4 bytes of SHA-256 of the key; 32 MiB limit. The `Hash` rule matches both KeePassXC 2.7.6 fixtures. Compatibility risks, retest on KeePass 2.62 files (LOT-008): a v2 file without `Hash` refused; an empty file refused; 64 hex + line break hashed; a broken `KeyFile` refused (KeePass may hash it); a parse error before the root hashed; a DTD with `KeyFile` refused | forum + black-box | derived (implemented, black-box via LOT-008) |
| G4 | Unknown XML elements/attributes, unknown header IDs, unknown variant-dictionary items, public custom data | **Preserve all of them** on round trip, byte-exact where possible; a higher minor version opens with a notice | decision (data-loss rule, AGENTS.md §0) | decided |
| G5 | Outer header field order | Write in ascending ID order, end marker last; read in any order | decision | decided |
| G6 | Binary pool deduplication | Deduplicate identical content with identical flags; keep unreferenced binaries on round trip | decision | decided |
| G7 | ChaCha20 outer cipher initial block counter | Black-box on KeePass-made files | black-box | derived |
| G8 | Which version to write | Write 4.0 unless a 4.1 feature is present (KeePass behaviour, kdbx_4.1.html); never downgrade a file opened as 4.1 | spec (kdbx_4.1.html) | decided |
| G9 | ISO text timestamps in KDBX 4 | Accept on read, write Base64 Int64 | decision (tolerant reader) | decided |
| G10 | Protected values order and set | Document order; protected = `Protected="True"` attributes, per the XSD | spec (XSD) to confirm in LOT-006 | derived |
| G11 | TOTP attributes (`TimeOtp-*`, KeePassXC `otp`, legacy `TOTP Seed`) | Read all three; write back the form the entry already uses; new entries: decision pending (`status: needs-decision`) | decision | derived |
| G12 | Passkey attributes (KeePassXC `KPEX_PASSKEY_*`, de facto) | Read and preserve; write in the same convention after black-box check with KeePassXC | black-box | derived |
| G13 | Argon2 `M` in bytes vs RFC 9106 in KiB | Convert `M / 1024`; refuse non-multiples of 1024 with a clear error | spec (kdbx.html) | decided |
| G14 | Twofish is not a built-in KeePass cipher (plugin), but KeePassXC writes it | Read-only, low priority (LOT-019), never offered when creating a database | spec (kdbx.html) | decided |
| G15 | Duplicate outer header IDs and duplicate variant-dictionary keys (spec silent) | Refuse a duplicate of a field read typed and a duplicate dictionary key, keys compared by UTF-8 bytes (ambiguous value); unknown header IDs and the 3.1 comment (ID 1) may repeat and are all kept (G4); these strict choices and the refused Bool other than 0/1 are a compatibility risk, retested on KeePass 2.62 files in LOT-008 | decision (unambiguous reading, LOT-002) | decided |
