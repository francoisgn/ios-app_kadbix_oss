# Project lessons

Append only. One lesson per line: what happened, what to do instead, the source (PR, issue, link).
The harness lessons (`.harness/docs/LESSONS.md`) apply too.

| # | Lesson | Source |
|---|---|---|
| K1 | AutoFill extensions are killed silently when the KDF needs more memory than the extension may use: check Argon2 `M` against the budget before deriving, and parse XML as a stream, never as a DOM | docs/research/AUDIT.md §3 (KeePassium #353, Strongbox #825, KeeForge memory tests) |
| K2 | Remote saves can be interrupted or overwritten by a provider's stale copy: write, verify, keep a backup, compare before saving, merge instead of overwrite | docs/research/AUDIT.md §3 (Strongbox #872, KeePassium #519); docs/research/PLATFORM.md §4 |
| K3 | The KDBX spec has gaps (3.1 layout, AES-KDF, XML key file v2): never fill them from another client's code; record them in docs/specs/KDBX-NOTES.md | docs/specs/README.md §5, ADR 0002 |
| K4 | Never rewrite or drop TOTP fields the user did not edit: keep `otp`, `TimeOtp-*` and legacy `TOTP Seed/Settings` byte-exact, history included | [AUDIT-KeeForge](../research/AUDIT-KeeForge.md) F-H1 |
| K5 | Every `Protected="True"` value consumes the inner keystream in document order, attachments of the 3.1 binary pool included; one skipped value silently garbles every later password | AUDIT-KeeForge F-H2 |
| K6 | Re-decrypt and compare every produced file before it replaces the original, not only after a key change | AUDIT-KeeForge F-M1, ADR 0004 |
| K7 | A master-key change re-encrypts or deletes every backup made with the old key, AutoFill copies included; backups never outlive the key they were made with | AUDIT-KeeForge F-M2 |
| K8 | Verify the KDBX 3.1 `HeaderHash` when present | AUDIT-KeeForge F-M3 |
| K9 | Hostile-file limits (memory, rounds) never refuse a file KeePass itself writes: warn on cost, refuse only what cannot be legitimate or cannot fit | AUDIT-KeeForge F-M4 |
| K10 | Anything Kadbix can read it can write back unchanged (inner stream, cipher, KDF), or it opens the file read-only and says why | AUDIT-KeeForge F-M5 |
| K11 | An empty password is a password, distinct from "no password" (confirm with KeePass 2.62, black-box) | AUDIT-KeeForge F-M6 |
| K12 | Conformance fixtures are written by KeePass 2.62 itself (plus KeePassXC), and every decoder is fuzzed | AUDIT-KeeForge F-M8 |
| K13 | Key files are parsed strictly: exact hex, `Hash` required and checked for v2, a size limit; no silent fallback to an empty secret | AUDIT-KeeForge F-L2, F-L4, F-L5, F-L8 |
| K14 | A test over its time limit is not always a hung test: before touching it, compare the timestamps of the other simulator's session log in the `.xcresult`. If neither makes progress over the same window, suspect the runner, not the test: lighten its load (one simulator at a time), and keep the test's own waits bounded | #262 (run 50822769989, attempt 1) |
| K15 | Reading the code does not show every copy of a secret: `Array(SHA256.hash(…))` goes through the iterator of swift-crypto's `Digest`, which makes an array of its own, freed unwiped, so each derived key left a copy although the visible one was wiped. Copy a digest or a MAC with `CryptoBackend.bytes(of:)`; build a secret with `[UInt8](secretCount:)` or `appendSecret`; check a wiping claim by searching freed memory for known secrets in an optimised build, not only by reading | #363 (swift-crypto 5.2.0, `Sources/Crypto/Digests/Digest.swift:55`) |
