# LOT-009: Inner header, binary pool, inner random stream

- **Module / layer:** engine (`Packages/KDBXKit/Sources/KDBXKit/`)
- **Model:** Claude Opus 5.5 (kadbix.orc.lot.009) → reviewer: another model, pending
- **Difficulty:** medium
- **Issue:** #18  ·  **Depends on:** LOT-004 (inner-stream set-up), LOT-008 (payload) (merged)

## Summary
From the decrypted KDBX 4 payload to what the XML reader (LOT-010) needs: the inner header (stream cipher, key,
binary pool, where the XML starts) and one inner random stream that unmasks the protected values in document order.
The same stream type serves KDBX 3.1 (LOT-018), whose stream ID and key are outer header fields.

## Sources
- https://keepass.info/help/kb/kdbx.html "Inner header" and "Inner encryption" (docs/specs/README.md §1.2): fields 0
  end ("exactly once, as the last header field"), 1 inner encryption algorithm (2 Salsa20, 3 ChaCha20; no other value
  is listed), 2 inner encryption key, 3 binary (`f ‖ C`, flag 0x01 protect in memory), binaries referenced by index;
  "the state is not reset"; Salsa20 and ChaCha20 key/nonce set-up.
- docs/specs/derived/KEEFORGE-132966f.md §G7 (inner counter 0), §G10 (document order, history included, empty value
  consumes nothing, white space around the Base64 ignored): prose facts, now checked black-box (KDBX-NOTES G7, G10).
- Lessons K5 (one skipped value garbles every later one), K10, K12 (docs/agents/LESSONS.md).
- LOT-008 observation: pykeepass writes inner header field 3 before field 1.

## Behaviour
- `InnerHeader(bytes:) throws(InnerHeaderError)`: TLV `UInt8 ‖ Int32 ‖ value`, fields in any order; negative length
  (`negativeLength`), value past the end (`truncated`, checked before any allocation), no end field
  (`missingEndOfHeader`); fields 1 and 2 required (`missingField`) and unique (`duplicateField`); field 1 is 4 bytes
  (`invalidField(1)`) and 2 or 3 (`unsupportedStreamID`); field 3 has its flags byte (`invalidField(3)`), repeats, keeps
  its order and its whole flags byte; identical binaries are not merged on read (G6); unknown IDs are kept raw in order
  (`unknownFields`, G4); a non-empty end value is kept (`endValue`). `xmlOffset` is where the XML starts.
- Secrets: the stream key and the contents of binaries with flag 0x01 are held in `SecretBytes` (wiped on release,
  best effort); `streamKey` is internal, the public path is `makeInnerRandomStream()`.
- `DecryptedPayload.innerHeader()`: parses the payload of a KDBX 4 file; a 3.1 payload throws `notKDBX4`. No change to
  `KDBXFile.swift` (LOT-018 edits its 3.1 branch in parallel).
- `InnerRandomStream(id:key:) throws(InnerRandomStreamError)`: ID 2 Salsa20, 3 ChaCha20 through the LOT-004 set-up
  helpers (`innerStreamSalsa20`, `innerStreamChaCha20`); other IDs `unsupportedStreamID` (G19). `unprotect(_:)` drops
  ASCII white space anywhere in the Base64 (as .NET `Convert.FromBase64String`, G10), decodes it (invalid:
  `invalidBase64`, no keystream used), XORs with the next keystream bytes and returns the plaintext as `SecretBytes`
  (now public, read-only), wiped on release. One instance per document, called in document order.

## Intended differences
- Stream IDs 0 and 1 are refused: kdbx.html lists only 2 and 3 (KeeForge read 0 as "no masking"); compatibility risk
  for very old files, KDBX-NOTES G19, #66.

## Data and compatibility
None persisted. New public API only.

## Tests
`InnerHeaderTests` (synthetic): field orders, Salsa20 ID, repeated binaries and flags, unknown IDs, end value, key
lengths, duplicates, missing fields, malformed fields, unsupported IDs, negative and huge lengths, every truncation,
random bytes, slices, 3.1 payload. `InnerStreamFixtureTests`: every pykeepass fixture and the KeePassXC re-save
(Twofish file, decrypted from the LOT-008/019 pieces since Twofish is not wired into `KDBXFile` yet, #64) have a
ChaCha20 stream, a 64-byte key and note.txt in the pool; every protected value decodes to its expected plaintext in
document order (7 pykeepass, 8 KeePassXC: two different orders); counter 1 does not decode; skipping one value garbles
the next; plaintext in wipeable storage; pycryptodome Salsa20 and ChaCha20 streams decode; white space around and inside the Base64; invalid Base64; unsupported IDs. Expected
values in `Fixtures/vectors/inner-stream.json` (generator `generate-inner-stream.py`, sources: MANIFEST.md and
keepassxc-cli 2.7.6). The protected values are found by a test-only scan of the XML text, not an XML reader (LOT-010).
Seen red against stubs (25 tests, 54 issues); a JSON value altered and the inner counter set to 1 both turn the
fixture suite red.

## Pending
- KeePass 2.62 files (owner fixtures): G7 inner and G10 second check.
- Writer side (public initialisers, fresh stream key, pool dedup): LOT-013.
- Which elements carry `Protected`, attribute spelling, the binary `Ref`: LOT-010. KDBX 3.1 protected pool binaries (K5)
  and the stream from outer fields 10 and 8: LOT-018.
- Twofish in `KDBXFile.decryptPayload`: #64.

## Lessons
None new; K5 applied (the order test and the skip test).
