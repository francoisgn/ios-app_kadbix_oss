# LOT-008: KDBX 4 payload (header hash and HMAC, HMAC block stream, decryption, GZip)

- **Module / layer:** engine (`Packages/KDBXKit/Sources/KDBXKit/`, system-library target `CZlib`)
- **Model:** Claude Opus 5.5 (kadbix.orc.lot.008) → reviewer: another model, pending
- **Difficulty:** hard
- **Issue:** #17  ·  **Depends on:** LOT-002 to LOT-007 (merged)

## Summary
The first lot that opens real files: from a KDBX 4.x file and a composite key to the verified, decrypted,
decompressed payload (inner header + XML), ready for LOT-009 (inner header, inner stream) and LOT-010 (XML).
Nothing is decrypted before it is authenticated.

## Sources
- https://keepass.info/help/kb/kdbx.html (docs/specs/README.md §1.2): key computation, header SHA-256 and HMAC, HMAC
  block stream, cipher UUIDs and IV lengths, KDF UUIDs and parameters, compression flag.
- docs/specs/derived/KEEFORGE-132966f.md §G2 (AES-KDF transform), §G7 (ChaCha20 outer cipher, counter 0), §G7.1
  (key schedule, framing): prose facts, now confirmed black-box (KDBX-NOTES G2, G7).
- RFC 1952 (GZip members), zlib.h (`windowBits` 15 + 16 for the GZip wrapper); zlib is the system library ADR 0003
  chose. The Linux CI image `swift:6.2` installs `zlib1g-dev`
  (https://github.com/swiftlang/swift-docker/blob/main/6.2/ubuntu/24.04/Dockerfile); every Apple SDK ships `libz`.
- AUDIT-KeeForge F-L1 (wipe payload buffers), F-L6 (trailing data is damage), F-M4 / K9 (limits never refuse a
  legitimate file), K1 (caller's memory ceiling).

## Behaviour
- `KDBXFile.decryptPayload(from:key:options:) throws(KDBXError) -> DecryptedPayload`. Order: parse the outer header
  (`OuterHeader`); refuse major 3 with `versionNotSupportedYet(3.1)`, before any KDF (since LOT-018: major 3 goes to `KDBX3Payload`); require the 64 bytes
  of hash and HMAC (`truncated`); check the header SHA-256 (`headerCorrupted`); check the cipher UUID
  (`unknownCipher`) and the IV length, 16 for AES-256 and 12 for ChaCha20 (`invalidEncryptionIV`); read and validate the
  KDF parameters (`kdf(KDFError)`); run the KDF; derive the keys; check the header HMAC in constant time
  (`wrongKeyOrCorrupted`: the only error a wrong key can cause); authenticate every block in constant time before
  using it (`blockStream(...)`); decrypt (`payloadCorrupted` on bad padding); decompress (`decompression(GZipError)`).
- `KDFParameters` dispatches on `$UUID`: AES-KDF (`S` Byte[32], `R` UInt64, never bounded, K9), Argon2d/Argon2id
  through `Argon2Parameters` (ranges, memory ceiling). Each parameter must have its spec type. `transform` takes a
  `shouldCancel` closure: Argon2 asks it before each slice, AES-KDF every 65 536 rounds (`aesKDF(...shouldCancel:)`).
- `KDBX4Keys`: cipher key SHA-256(S ‖ T), HMAC base SHA-512(S ‖ T ‖ 0x01), block key SHA-512(UInt64 LE i ‖ base),
  header key = block key of 2^64 − 1; held in `SecretBytes`.
- `HMACBlockStream.decode`: block sizes are checked against the remaining bytes before anything is read (no
  allocation from an unchecked length); negative size, cut block, missing final empty block, bytes after it (G17) are
  typed errors. `encode` (blocks of 1 MiB, then the empty block) serves the tests and the writer (LOT-013).
- ChaCha20 outer cipher: IV as nonce, counter 0 (G7). AES-256-CBC: PKCS#7 through `CryptoBackend`.
- `GZip.decompress`: system zlib, all members (RFC 1952 §2.2), ceiling checked before each 64 KiB chunk is kept
  (`outputAboveCeiling`); CRC and length checked by zlib. `GZip.compress` serves the tests and the writer.
- `KDBXOpenOptions`: `argon2MemoryCeilingBytes` (default the KDBX maximum), `maximumDecompressedBytes` (default
  2 GiB − 1), `shouldCancel`. The defaults refuse nothing legitimate; real callers pass what they can afford (K1).
- Secrets: composite key copy, T, header and block keys, cipher key and the compressed plaintext are zeroed after use;
  `DecryptedPayload` keeps the payload in `SecretBytes` (best effort, F-L1). PKCS#7 padding is removed in place and
  the plaintext is wiped when the padding is bad (`PKCS7.removePadding`, shared with Twofish).
- Cancellation: `shouldCancel` is asked during the KDF, before each block, before decompressing and before each
  64 KiB of GZip output. Each block is hashed in place (incremental HMAC) and copied once.
- Memory: the GZip output buffer never reserves more than the ceiling; peak while growing is under 2 × ceiling +
  64 KiB besides the input. Defaults are for trusted files; the keyless cost of a hostile header is accepted under
  K9 (KDBX-NOTES G18).

## Intended differences
- Bytes after the final empty block, and non-GZip bytes after a GZip member, are refused (KDBX-NOTES G17, #62),
  where KeeForge ignored them (F-L6).
- GZip reads every member; KeeForge read only the first (F-L6).

## Data and compatibility
None (no persisted data). New public API only.

## Tests
`KDBX4KeysTests` (Python hashlib vectors, `Fixtures/vectors/kdbx4-keys.json`), `KDFParametersTests`,
`HMACBlockStreamTests`, `GZipTests` (Python gzip vectors, `Fixtures/vectors/gzip.json`), `KDBXFileTests`: every
pykeepass fixture opens (password from `composite-key.json`, raw key file) and its payload holds the inner header,
the attachment and the XML of MANIFEST.md; ChaCha20 counter 0 versus 1; KeePassXC 3.1 files refused in under a
second; wrong password, missing key file; flipped header, hash, HMAC, block HMAC, ciphertext, final block, size
sign; truncations; a flipped bit every 7 bytes and a cut every 61 bytes never open; unknown cipher, IV length; Argon2
ceiling; cancellation; bomb, bad padding and bad GZip inside an authenticated payload. Seen red against stubs, and
with the block-HMAC and header-HMAC checks disabled (mutants killed). Benchmark: `KDBXPayloadBenchmark`
(docs/PERFORMANCE.md §Measurements).

## Pending
- Black-box on KeePass 2.62 files (owner, `fixtures.owner`): G2, G7, G15, G17 and #57 (G16). Result (LOT-011): KeePass 2.62 does write m < 8p; Argon2d read as KeePass computes it since LOT-005b, Argon2id still refused (G16).
- KDBX 3.1 (KeePassXC fixtures, XML v2 key files of G3): LOT-018.
- Inner stream counter (G7, inner part) and the inner header: LOT-009. Observed: pykeepass writes inner header field 3
  (binary) before field 1, so the inner header reader must accept any field order.

## Lessons
None new; K1, K9 and F-L6 applied.
