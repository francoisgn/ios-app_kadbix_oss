# LOT-018: KDBX 3.1 read, up to the decrypted XML

- **Module / layer:** engine (`Packages/KDBXKit/Sources/KDBXKit/`)
- **Model:** Claude Opus 5.5 (kadbix.orc.lot.018) → reviewer: another model, pending
- **Difficulty:** medium
- **Issue:** #27  ·  **Depends on:** #17 (LOT-008, merged)

## Summary
Many databases in use are still KDBX 3.1 (KeePassXC 2.7's CLI writes nothing else, KeePass 2.x saves 3.1 when no
4.x feature is needed). This lot opens them up to the decrypted XML and the inner-stream parameters, through the same
entry point and payload type as KDBX 4, for LOT-009 (inner stream) and LOT-010 (XML, `Meta/HeaderHash`).

## Sources
- https://keepass.info/help/kb/kdbx_4.html (docs/specs/README.md §1.8): the 3.1 deltas: 2-byte field lengths, AES-KDF
  seed and rounds in fields 5 and 6 ("KDBX 3.1 only supports AES-KDF"), 16-byte IV, header SHA-256 in the XML
  (`Meta/HeaderHash`), blocks checked by a SHA-256 after decryption (MAC-then-Encrypt), inner stream ID and key in the
  outer header.
- https://keepass.info/help/kb/kdbx.html (§1.2): AES-256-CBC with PKCS#7, the compression flag, the cipher key
  SHA-256(master seed ‖ T) of the key computation.
- docs/specs/derived/KEEFORGE-132966f.md §G1.2 (field sizes, field 10 = 2), §G1.3 (no hash or HMAC after the header,
  stream start bytes first in the plaintext), §G1.4 (hashed block layout, zero hash on the final block), §G1.6
  (HeaderHash range): prose facts, now confirmed black-box on the KeePassXC 2.7.6 files (KDBX-NOTES G1).
- Lessons K8 (verify `HeaderHash` when present), K9 (rounds never bounded), K1 (cancellation), K12 (fixtures from
  reference writers).

## Behaviour
- `KDBXFile.decryptPayload(from:key:options:)` sends major 3 to `KDBX3Payload`; KDBX 4 is unchanged.
- Order, every structural check before the KDF: minor must be 1 (`versionNotSupportedYet` otherwise); cipher and IV
  through the shared `checkCipher` (AES-256; ChaCha20 is refused by its 16-byte 3.1 IV); field 9 and field 5 must be 32
  bytes (`header(.invalidField)`); the ciphertext must be non-empty whole 16-byte blocks (`truncated`). Then AES-KDF
  with the seed and rounds of fields 5/6 through the shared `KDFParameters.aesKDF` and `KDBXFile.transformedKey`
  (cancellable, rounds unbounded, as LOT-008). Then cipher key SHA-256(master seed ‖ T) (`KDBX4Keys.cipherKey`),
  AES-256-CBC through the shared `KDBXFile.decrypt`; the 32 stream start bytes compared in constant time with field 9.
  A bad padding and a mismatch are both `wrongKeyOrCorrupted`: 3.1 has no MAC to tell a wrong key from damage. Then
  `HashedBlockStream.decode` (each block's SHA-256 checked in constant time before its bytes are kept; indices in
  order; final block of size 0 with a zero hash; nothing after it; sizes checked before reading; `shouldCancel` before
  each block) → `hashedBlockStream(...)`. Then the shared `KDBXFile.decompress` (GZip ceiling, cancellation).
- Output: `DecryptedPayload` with `bytes` = the XML (no inner header in 3.1), `headerHash` = SHA-256 of the outer
  header bytes (also set for KDBX 4: the stored hash), `legacyInnerStreamID` / `legacyInnerStreamKey` = fields 10 and
  8 raw (nil for KDBX 4), and `makeLegacyInnerRandomStream()`, LOT-009's `InnerRandomStream(id:key:)` built from
  them (nil for KDBX 4, which uses `innerHeader().makeInnerRandomStream()`). No XML parsing here.
- **HeaderHash (K8)**: the comparison with `Meta/HeaderHash` needs the XML; it lands in LOT-010, against
  `DecryptedPayload.headerHash`. Until then, a 3.1 header byte that feeds no key (comment, end-of-header data,
  compression flag) can change without this layer noticing; the test `headerHashCatchesWhatTheKeyDoesNot` pins it.
- Secrets: T, the composite key copy, the plaintext and each block copy are zeroed after use; the XML is held in
  `SecretBytes` as for KDBX 4. Field 8 stays in `OuterHeader` (not wiped), as before this lot.

## Intended differences
- KeeForge reads any field length; Kadbix refuses fields 5 and 9 that are not 32 bytes, before the KDF.
- KeeForge never checks `Meta/HeaderHash` (F-M3); Kadbix exposes it for LOT-010 to check (K8).
- Bytes after the final hashed block are refused (same rule as G17).

## Data and compatibility
None (read only, nothing persisted). Public API added: `KDBXError.hashedBlockStream`, `HashedBlockStreamError`,
`DecryptedPayload.headerHash`, `legacyInnerStreamID`, `legacyInnerStreamKey`, `makeLegacyInnerRandomStream()`.

## Tests
`HashedBlockStreamTests` (synthetic streams: round trip, slice, flipped hash/data, wrong or swapped indices, non-zero
final hash, framing, huge size, cancellation). `KDBX3FileTests` on the KeePassXC 2.7.6 fixtures (password from
`composite-key.json`): every file opens to XML with `<KeePassFile`, the MANIFEST titles in the full-content files,
the Base64 header hash in the XML's `<HeaderHash>`, Salsa20 (2) and a 32-byte key; the plaintext layout of derived
G1.3/G1.4; missing key file and any other T refused; flipped master seed, IV, field 9, ciphertext at the start, middle
and end; a flipped byte every 3 ciphertext bytes and a cut every 7 bytes never open; truncations, field sizes, unknown
cipher, ChaCha20, minor 0 and cancellation refused before the KDF (under a second); short plaintext, damaged stream,
trailing bytes, bad GZip and a bomb inside a decrypted payload. Seen red against stubs; mutant with the start-bytes
check removed killed; a changed fixture password in the JSON turns the tests red. KDBX 4 tests unchanged and green.

Cost: the fixtures use 4.1 to 5.9 million AES-KDF rounds, about 15 s each in a Linux debug build (swift-crypto
`AES.permute` expands the key on every call). Each fixture pays one KDF per run; tamper tests reuse a T cached in the
test target. The suite takes about 55 s of wall time on 4 cores.

## Pending
- Files written by KeePass 2.62 itself (owner, `fixtures.owner`): block size (1 MiB per derived G1.4, unproven since
  each fixture is one block), field sizes, 3.0 files (minor 0, refused for now).
- `Meta/HeaderHash` comparison, mandatory for 3.1: LOT-010 (K8, recorded on #19). Unmasking the 3.1 protected values
  with the stream (G1.5 black-box): LOT-010. 3.1 attachments in
  `Meta/Binaries` (derived G1.8): LOT-010.
- Twofish in 3.1: works as soon as the cipher dispatcher (`KDBXFile.checkCipher`/`decrypt`) accepts it (LOT-019).

## Lessons
None new; K8 prepared (hash exposed), K9 and K1 applied.
