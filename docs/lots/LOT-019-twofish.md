# LOT-019: Twofish read

- **Module / layer:** engine (`Packages/KDBXKit/Sources/KDBXKit/Crypto/`)
- **Model:** Claude Opus 5.5 (kadbix.orc.lot.019) → reviewer: another model, pending
- **Difficulty:** medium
- **Issue:** #28  ·  **Depends on:** #12 (LOT-003, merged)

## Summary
KeePassXC users can pick Twofish as the outer cipher, and KeePass users get it through a plugin. Kadbix must open
those files (read only, never offered when creating, KDBX-NOTES G14), so the engine needs Twofish-256 and its CBC
mode, ready for the LOT-008 cipher dispatcher.

## Sources
- B. Schneier, J. Kelsey, D. Whiting, D. Wagner, C. Hall, N. Ferguson, "Twofish: A 128-Bit Block Cipher", 15 June
  1998, §4 (https://www.schneier.com/wp-content/uploads/2016/02/paper-twofish-paper.pdf). Implemented from its prose
  and equations only; no implementation (C or other) was read.
- The authors' test-value diskette (https://www.schneier.com/wp-content/uploads/2015/12/twofish-kat.zip, data files
  only), KEYSIZE=256 sections, and the NIST AES-candidate KAT/MCT description §4.3–4.4 for the Monte Carlo loops.
- CBC: NIST SP 800-38A §6.2; PKCS#7: RFC 5652 §6.3 (the shared `PKCS7` helper, previously private to the AES code).
- Cipher UUID: no published source (kdbx.html, plugin page): black-box with keepassxc-cli 2.7.6 (G14, #60).

## Behaviour
- `Twofish(key:)` takes exactly 32 bytes (`CryptoError.invalidKeyLength` otherwise) and precomputes K0…K39 and the
  four key-dependent g tables ("full keying", paper §5); `deinit` zeroes them (AGENTS.md §3.8).
- `cbcDecrypt(_:iv:padding:)`: 16-byte IV, whole blocks, PKCS#7 checked and removed by default; typed errors
  (`invalidIVLength`, `invalidDataLength`, `invalidPadding`). `cbcEncrypt` exists for tests and fixture tooling only.
- Not wired into the file path: LOT-008 owns the dispatcher and calls `cbcDecrypt` for UUID AD68F29F…. Since Kadbix
  never writes Twofish, a Twofish file opens read-only and says why (lesson K10), unless a later decision allows
  re-encrypting it with AES or ChaCha20 on save.
- Side channel: table lookups indexed by secret data are not constant time (documented in `Twofish.swift`). Accepted:
  offline decryption of the user's own file after the HMAC check, never a network oracle.

## Intended differences
128- and 192-bit keys (paper §4.3) are refused: KDBX always derives a 32-byte key.

## Data and compatibility
None (read only, nothing persisted).

## Tests
`TwofishTests`: key schedule against ECB_IVAL.TXT (S-box key words and 40 subkeys), encryption and decryption of the
434 ECB KAT values (TBL, VK, VT, IVAL), three outer iterations each of the CBC encrypt and decrypt Monte Carlo tests
(10 000 blocks each), SP 800-38A chaining, PKCS#7 round trip and refusals, size refusals, zeroisation.
`TwofishFixtureTests`: the KeePassXC-written `pykeepass/kdbx40-aeskdf-twofish-nocompress.kdbx` decrypts (header and
block HMACs, CBC, PKCS#7, inner header, XML). Vectors are data (`Fixtures/vectors/twofish.json`, generator
`generate-twofish.py`). Release benchmark: docs/PERFORMANCE.md.

## Pending
- #60 (G14): a file written by KeePass 2.62 with the TwofishCipher plugin, to confirm the plugin's UUID and padding.
- `TwofishFixtureTests` walks the HMAC block stream itself: test-only; replaced by LOT-008's payload decryption.
- Benchmark on the Mac (Apple silicon) when the ready PR runs there.

## Lessons
None new.
