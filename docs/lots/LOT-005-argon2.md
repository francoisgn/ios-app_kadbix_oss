# LOT-005: Argon2d and Argon2id

- **Module / layer:** engine (`Packages/KDBXKit/Sources/KDBXKit/Crypto/`)
- **Model:** Claude Opus 5.5 (kadbix.orc.lot.005) → reviewer: another model, pending
- **Difficulty:** hard
- **Issue:** #14  ·  **Depends on:** #12 (LOT-003, merged)

## Summary
KDBX 4 files derive their key with Argon2d or Argon2id. CryptoKit has no Argon2 and no BLAKE2, so the engine needs its
own, in Swift, fast enough that unlocking is no slower than the reference implementation, and able to refuse a
file whose memory cost the caller cannot afford before it allocates anything.

## Sources
- RFC 9106 (Argon2) §3.1–3.6 and the §5 vectors; RFC 7693 (BLAKE2b) §2–3, Appendix A and the Appendix E self-test.
- KDBX parameters `V`, `S`, `I`, `M` (bytes), `P`: https://keepass.info/help/kb/kdbx.html (docs/specs/README.md §1.2);
  32-byte tag, no secret, no associated data: kdbx_4.html.
- Version 0x10: Argon2 specification v1.3, Appendix C.1 (KDBX-NOTES G16).
- Black-box oracles, run and never read: the `argon2` CLI (Ubuntu 0~20190702) for 10 vectors
  (`Tests/KDBXKitTests/Fixtures/argon2-cli/generate.sh`), Python `hashlib.blake2b` for 6 extra BLAKE2b vectors.

## Behaviour
- `Argon2Parameters(variant:version:salt:iterations:memoryBytes:parallelism:memoryCeilingBytes:)` checks the KDBX
  ranges (version 0x10/0x13, salt 8…0x3FFFFFFF bytes, I 1…0xFFFFFFFF, M 8192…0x7FFFFFFF bytes and a whole number of
  KiB (G13), P 1…0x00FFFFFF), then compares the memory to allocate (max(m', 8p) KiB, LOT-005b below) with the
  caller's ceiling. Each refusal is a typed `Argon2Error` and happens before anything is allocated. The default ceiling is the
  KDBX maximum, so by default no legitimate value is refused (lesson K9). That default lets a file allocate up to
  2 GiB: every real caller (unlock, AutoFill LOT-031) must pass the memory it can afford as the ceiling (lesson K1).
- `deriveKey(from:)` returns the 32-byte tag. The matrix is one 64-byte-aligned buffer. The lanes of each slice
  run in parallel (`DispatchQueue.concurrentPerform`), and per-segment scratch is on the stack, so the block loop
  never allocates. The matrix is zeroed and then freed before returning.
- Cancellation: `deriveKey(from:shouldCancel:)` asks the closure before each slice of each pass (the API is
  synchronous; an async caller passes `{ Task.isCancelled }`) and throws `Argon2Error.cancelled`, with the matrix
  zeroed and freed on that path too.

## Intended differences
Version 0x10 per G16. Argon2d with m < 8p, which RFC 9106 §3.1 forbids, is read as KeePass 2.62 computes it (LOT-005b below).

## Data and compatibility
None (no persisted data).

## Tests
`BLAKE2bTests` (RFC 7693 A and E, hashlib vectors, incremental splits, refusals) and `Argon2Tests` (H' on both sides of
64 bytes and at 1024, RFC 9106 §5.1–5.3 including Argon2i, the 10 CLI vectors through the core and the 8 with 32-byte tags
through the KDBX entry point, every validation boundary, the ceiling). Official and hashlib vectors are data, not literals (owner decision, gitleaks):
`Tests/KDBXKitTests/Fixtures/vectors/argon2-blake2b.json` (id, source, hex fields), read by the generic
`TestVectors.load(_:)`; generator script in the PR. Release benchmark: `docs/PERFORMANCE.md`
§Measurements.

## Pending
- Benchmark on the Mac (Apple silicon) when the ready PR runs there.

## Lessons
None new. K1 and K9 are applied by the ceiling argument and its default.

## LOT-005b: fewer than 8 KiB per lane (#79, #57, G16)
KeePass 2.62 writes and re-opens M = 8 KiB with P = 2 or 4 (and 15 KiB with P = 2), which RFC 9106 §3.1 and the
`argon2` CLI refuse. Owner decision (#57, `docs/DECISIONS.md` `kdf.argon2_lane_minimum`, lesson K9): read them as
KeePass computes them. Black box (`Fixtures/keepass-2.62/MANIFEST.md`): H_0 holds the stated m, the matrix has 8p
blocks. Every KeePass tag and fixture is Argon2d, so only Argon2d is accepted below 8p: Argon2id (whose address blocks
carry m') keeps `memoryBelowLaneMinimum` (app: unsupported) until KeePass Argon2id tags exist (#210; PR #201 review).
`Argon2.blockCount` returns max(m', 8p), equal to m' for every RFC input; the RFC and CLI vectors are
unchanged. The memory ceiling compares those 8p blocks, so a header with M = 8 KiB and a huge P is refused before
allocating (K1). The core refuses m < 8 KiB with `memoryOutOfRange`. Version 0x11 stays refused (`unsupportedVersion`). Tests: KeePass's 4 `argon2` tags of
`vectors/keepass-2.62.json` through the KDBX entry point, the block count on both sides of 8p, the ceiling on 8p
blocks, Argon2id refused at (8,2), (8,4), (15,2), 0x11, and `kdbx40-argon2d-aes-8kib-p2` opening with KeePass's content (`ReferenceFixtureTests`). Also #77:
`let matrix` in `Argon2.hash`.
