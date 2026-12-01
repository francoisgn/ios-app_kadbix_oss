# KeeForge: critical security and robustness audit (dirty-room output)

- Source: https://github.com/KeeForge/KeeForge, commit `132966fadfe6ae0c7a083ec7c4933822b65ed79e`
  (2026-11-30). GPL-3.0; this file describes behaviour only, in my own words.
- Method: static reading of the KDBX core packages, the XML layer, the model mapping, the save
  path, Keychain/biometrics, AutoFill memory checks, CI and dependencies. One behaviour (hex
  parsing) was confirmed by running the same standard-library call. Nothing else was executed;
  findings marked **unverified** need a test before anyone relies on them.
- Each finding: severity, evidence (path:line at the SHA), failure scenario, lesson for Kadbix
  written as a requirement.

Overall: the cryptographic core is careful (HMAC before decrypt, constant-time compares, fresh
randomness per save, resource limits on hostile KDF parameters, atomic replace with
compare-and-swap). The real weaknesses are in the semantic layer (lossy model mapping that
rewrites user data on every save), the read-only 3.1 path, interoperability edge cases, and
test evidence that relies on third-party writers rather than KeePass itself.

---

## High

### F-H1. TOTP data silently rewritten or dropped on every save
- **Evidence.** `KeeForge/Models/KDBXParser.swift:128-132` (every string whose name starts with
  `TimeOtp-`, plus `TOTP Seed` and `TOTP Settings`, is removed from the entry's fields at load,
  whether or not a TOTP configuration was built from it); precedence `KDBXParser.swift:181-221`
  (an `otp` URI wins over native fields); writer `KeeForge/Models/KDBXWriter.swift:181-202`
  (native fields are written only when no `otp` URI and no KeeOTP source exist; legacy fields
  are written back as `TimeOtp-*`); digits sanitising `KDBXParser.swift:381-384`.
- **Failure scenarios.**
  1. An entry carries both a KeePassXC `otp` URI and KeePass 2.x `TimeOtp-*` fields (common
     when a vault is shared between the two apps). Any save in KeeForge, even of another
     entry, deletes the `TimeOtp-*` fields from that entry and from its history. KeePass 2.x,
     which uses `TimeOtp-*`, stops generating codes.
  2. A stray `TimeOtp-Period`/`TimeOtp-Length` without a secret, or a second secret field in
     another encoding, is deleted.
  3. Legacy `TOTP Seed` + `TOTP Settings` "30;S" (Steam): "S" is not a number, digits become
     6, and the entry is rewritten as standard 6-digit `TimeOtp-*`. The Steam marker is gone
     from the file; codes are wrong in every client from then on.
- **Lesson (requirement).** Kadbix MUST NOT drop or rename any entry string it did not edit.
  Interpreting TOTP fields MUST be a read-only view over the stored strings; writing a TOTP
  configuration MUST only touch the strings of the format the user edited. Round-trip tests
  MUST cover entries carrying several TOTP formats at once, history copies of them, and Steam
  settings.

### F-H2. KDBX 3.1 protected pool attachments desynchronise the inner stream (unverified in the wild)
- **Evidence.** The reader unmasks only elements named `Value`
  (`Packages/KDBXXML/Sources/KDBXXML/DocumentReader.swift:69-81`); 3.1 `Meta/Binaries/Binary`
  elements are kept as opaque Meta children (`DocumentReader.swift:144-166`) and never read
  as attachments (`KeeForge/Models/Attachment.swift:23-70` only decodes the KDBX 4 pool).
- **Failure scenario.** A 3.1 file whose pool contains an item with `Protected="True"`
  (KeePass masks such items with the inner stream; they come before all entries in document
  order). KeeForge does not consume keystream for it, so every protected value after it,
  i.e. every password, decodes to garbage without an error. The user sees wrong passwords and
  may copy/autofill them. Separately, all 3.1 attachments are invisible. Whether current
  KeePass/KeePassXC builds ever write protected pool items is unverified; older writers may.
- **Lesson.** Kadbix MUST unmask every element carrying `Protected="True"` in document order,
  whatever its name or position, and MUST fail loudly (not show garbage) if a protected value
  cannot be decoded or if a sanity check (e.g. valid UTF-8 of known fields) fails. Kadbix MUST
  read the 3.1 binary pool (including `Compressed` and `Protected`).

---

## Medium

### F-M1. Ordinary saves are not verified by decrypting the produced file
- **Evidence.** `KeeForge/Services/Persistence/LocalDatabaseSaver.swift:470-478` re-opens the new
  bytes only for a master-key change or an encryption-settings change; ordinary saves go
  straight to backup + replace. Read-back after replace compares bytes with the intended bytes
  (`LocalDatabaseSaver.swift` around 1163-1165), which proves the write, not the content.
- **Failure scenario.** A serializer bug (wrong protected-value order, malformed fragment,
  bad header) produces a file that no client can open, and it replaces the good file. Backups
  (five kept) mitigate it, but cloud sync can propagate the bad file first.
- **Lesson.** Before replacing the target, Kadbix MUST fully re-open the bytes it is about to
  write (header, HMACs, decryption, decompression, XML parse, protected-value decode) with the
  same key, and compare the decoded tree with the in-memory model. Only then replace.

### F-M2. Backups made with an old master key survive a master-key change
- **Evidence.** A backup of the previous file is written before every save
  (`LocalDatabaseSaver.swift:480-487`); rotation keeps 5, and backups suffixed for AutoFill
  are never rotated (`KeeForge/Services/Persistence/DatabaseListStore.swift:2341-2360`).
  No purge on rekey was found (searched for backup removal; only database removal deletes the
  folder, `DatabaseListStore.swift:611`). Backups live in Application Support, which is not
  excluded from device backups (only favicons are excluded,
  `KeeForge/Services/AppSupport/FaviconService.swift:174`). Purge-on-rekey: **unverified**
  (not found).
- **Failure scenario.** A user changes a leaked master password. Copies encrypted with the
  leaked password remain on the device and in iCloud/computer backups indefinitely and open
  with the old password.
- **Lesson.** On master-key change Kadbix MUST delete (or re-encrypt) every local backup and
  cache made under the old key after the new file is safely committed, MUST tell the user
  that external copies (cloud history, device backups) still hold the old key, and SHOULD
  exclude its own backups from device backup.

### F-M3. KDBX 3.1 header hash is never checked
- **Evidence.** The 3.1 header is unauthenticated except for the stream start bytes
  (`Packages/KDBXKit/Sources/KDBXKit/KDBXContainer+KDBX3.swift:64-101`); `Meta/HeaderHash` is
  never compared (only listed for element order, `Packages/KDBXXML/Sources/KDBXXML/ChildOrder.swift:10`).
- **Failure scenario.** Someone with write access but no key edits header fields that do not
  feed the key check (unknown/comment fields, inner stream ID, compression flags). KeePass
  rejects such a file; KeeForge opens it or fails later with a misleading error. Impact is
  limited because 3.1 is read-only in KeeForge, but it is a spec deviation.
- **Lesson.** When `Meta/HeaderHash` is present in a 3.1 file, Kadbix MUST verify it
  (constant time) against SHA-256 of the exact header bytes and refuse on mismatch.

### F-M4. AES-KDF round cap refuses legitimate KeePass files
- **Evidence.** `Packages/KDBXKit/Sources/KDBXKit/KDBXKeyDerivation.swift:76` and 171-172
  (maximum 100,000,000 rounds; also refuses 0).
- **Failure scenario.** KeePass's "1 second delay" button on a fast desktop can set AES-KDF
  rounds above 100 million (unverified on a specific machine). Such a vault cannot be opened at
  all, with a "parameter out of range" error.
- **Lesson.** Kadbix MUST accept any round count the format allows. Resource limits for
  hostile files MUST be expressed as a user-visible, cancellable cost (estimated time from a
  benchmark, with a confirm/cancel prompt), never as a silent hard refusal of a valid file.

### F-M5. KDBX 4 files with a Salsa20 inner stream can be opened but not saved
- **Evidence.** `Packages/KDBXKit/Sources/KDBXKit/KDBXContainerWriter.swift:83-89` (only stream ID
  0, which it upgrades, or ChaCha20 are accepted when reusing a header).
- **Failure scenario.** A 4.x file written by a third-party tool with Salsa20 opens, the user
  edits, and the save fails. All protected values are re-masked with a fresh key on every
  save anyway, so switching to ChaCha20 would have been harmless.
- **Lesson.** On save Kadbix MUST always write a ChaCha20 inner stream with a fresh 64-byte
  key, regardless of the stream the file was read with.

### F-M6. Empty master password treated as "no password"
- **Evidence.** `Packages/KDBXKit/Sources/KDBXKit/KDBXCrypto.swift:55-57` (an empty string
  contributes nothing to the composite key); creation/rekey map "" to "no password"
  (`KeeForge/ViewModels/DatabaseCreationViewModel.swift:159`, 195, 264).
- **Failure scenario.** A KeePass database created with the password box ticked but empty
  (alone or with a key file) has SHA-256 of zero bytes in its composite key. KeeForge cannot
  open it, and gives a "wrong credentials" error. KeePass's exact behaviour is **unverified**
  here (my knowledge: KeePass distinguishes the two; KeePassXC retries with an empty password).
- **Lesson.** Kadbix MUST model "no password" and "empty password" as different credentials,
  and when the user leaves the field empty it SHOULD try both before reporting a wrong key.

### F-M7. Supply chain: CI actions pinned by moving tag, unpinned tools
- **Evidence.** `.github/workflows/tests.yml:51` and others use `actions/checkout@v7`,
  `actions/upload-artifact@v7`, `actions/download-artifact@v8` (tags, not commit SHAs);
  `tests.yml:61`, 153 install `xcodegen` from Homebrew unpinned. Argon2 comes from the
  reference repository pinned to a 2021 revision
  (`Packages/KDBXKit/Package.swift:16-19`), which is good pinning but an unmaintained C
  dependency with threads; Twofish is vendored C-derived code (table-based, not constant time).
- **Failure scenario.** A compromised action tag or Homebrew formula runs in CI with access to
  signing configuration or secrets.
- **Lesson.** Kadbix CI MUST pin third-party actions by full commit SHA, pin tool versions,
  and run with least-privilege tokens; crypto dependencies MUST be pinned by revision with a
  documented review and update policy.

### F-M8. No tests against files produced by KeePass itself; no fuzzing
- **Evidence.** Fixtures are generated with pykeepass and keepassxc-cli
  (`TestFixtures/generators/_common.py`, `TestFixtures/README.md` table); the 3.1 fixture has
  no attachments (`Packages/KDBXXML/Tests/KDBXXMLTests/Fixtures/legacy-kdbx31.xml:34`); no fuzz
  or mutation testing of the binary or XML parsers was found.
- **Failure scenario.** F-H2, F-M3, F-M6, F-L6 are exactly the kind of bugs that only show up
  with files written by the reference implementation or with malformed input.
- **Lesson.** Kadbix MUST keep a corpus of files written by KeePass 2.62 (3.1 and 4.x, every
  cipher and KDF, key-file kinds, attachments, history, TOTP, protected custom fields) with
  the expected plaintext recorded by hand, and MUST fuzz the header, block, decompression,
  VariantMap, key-file and XML readers in CI (crash-free, bounded memory and time).

---

## Low

### F-L1. Plaintext residues in memory
- **Evidence.** The decrypted payload and decompressed XML are ordinary buffers that are not
  wiped (`Packages/KDBXKit/Sources/KDBXKit/KDBXContainer.swift:221-243`); protected values are
  decoded into ordinary strings during parsing
  (`Packages/KDBXXML/Sources/KDBXXML/DocumentReader.swift:79-80`); protected values inside
  unknown fragments are kept as plaintext for the whole session
  (`Packages/KDBXXML/Sources/KDBXXML/OpaqueXMLNodes.swift:8-9`), unlike modelled secrets which
  are sealed with a per-session key. Argon2 output copy is not wiped
  (`KDBXKeyDerivation.swift` near the end of the Argon2 wrapper).
- **Failure scenario.** A memory dump of the app or the AutoFill extension recovers
  usernames, notes and some protected values long after unlock.
- **Lesson.** Kadbix MUST keep decrypted payload buffers in wipeable storage and wipe them
  after parsing, MUST seal every protected value (including ones inside unknown fragments)
  immediately after unmasking, and MUST document which residues the platform makes
  unavoidable.

### F-L2. Silent fallbacks that turn errors into empty secrets
- **Evidence.** If sealing a value with the session key fails, the password, passkey private
  key or TOTP secret becomes empty instead of failing the load
  (`KeeForge/Models/KDBXParser.swift:114-122`, 189); decrypting a sealed value that is not
  valid UTF-8 returns an empty string (`KeeForge/Models/EncryptedValue.swift:32-34`);
  protected values are decoded as lossy UTF-8 (`DocumentReader.swift:79`).
- **Failure scenario.** A rare failure loads an entry with an empty password; the next save
  writes the empty password to disk. Lossy decoding of a non-UTF-8 protected value changes its
  bytes on save.
- **Lesson.** Any failure to decode, seal or unseal a secret MUST abort the operation with an
  error; Kadbix MUST never substitute an empty or replacement-character value for user data.

### F-L3. Meta/MemoryProtection ignored for new entries
- **Evidence.** New entries only protect fields the user flagged
  (`KeeForge/Models/DatabaseDraft.swift:1319-1336`); `MemoryProtection` is kept as opaque Meta
  XML and never consulted (`DocumentReader.swift:144-166`).
- **Failure scenario.** A user who enabled "protect user name/notes" in KeePass gets new
  entries with those fields unprotected; other clients then hold them unmasked in memory.
- **Lesson.** Kadbix MUST apply `Meta/MemoryProtection` flags to standard fields of new and
  edited entries.

### F-L4. Hex key-file parsing accepts sign characters
- **Evidence.** `Packages/KDBXKit/Sources/KDBXKit/KDBXKeyFile.swift:113-123` decodes each pair
  with the standard integer parser, which accepts "+f" (15) and "-0" (0); confirmed by running
  the same parse in Swift 6. Applies to 64-byte key files (43-52) and XML 2.0 data (92-100).
- **Failure scenario.** A 64-byte file that is not pure hex is decoded instead of hashed, so
  KeeForge and KeePass derive different keys; the database opens in one app and not the
  other. Very unlikely in practice.
- **Lesson.** Kadbix MUST accept exactly the characters 0-9, a-f, A-F in hex key material.

### F-L5. XML key-file Hash check accepts an empty or short hash
- **Evidence.** `KDBXKeyFile.swift:99-106` compares only as many bytes as the attribute holds;
  an empty attribute passes. Comparison is not constant time (not secret-dependent in a useful
  way, so cosmetic).
- **Lesson.** Kadbix MUST require the `Hash` attribute, when present, to be exactly 4 bytes
  (8 hex digits) and MUST refuse otherwise.

### F-L6. Lenient readers hide damage
- **Evidence.** Header length fields are not checked against expected sizes (master seed, IV,
  cipher UUID) and longer integer fields are accepted
  (`Packages/KDBXKit/Sources/KDBXKit/DataReader.swift:31-37`); a 3.1 file with an empty
  stream-start-bytes field skips the key check entirely
  (`KDBXContainer+KDBX3.swift:90-94`); GZip falls back to zlib and raw deflate and ignores
  data after the first member (`Packages/KDBXKit/Sources/KDBXKit/Gzip.swift:9-23`, 65-88);
  bytes after the terminating HMAC block are ignored (`KDBXContainer.swift:390-409`);
  base64 of protected values ignores unknown characters (`DocumentReader.swift:72-75`);
  VariantMap booleans accept any length (`KDBXVariantMap.swift:110-112`).
- **Failure scenario.** A damaged or crafted file opens with partial content or a wrong-key
  error instead of a precise "damaged" error; a truncated/garbled tail is silently lost and
  then overwritten on the next save.
- **Lesson.** Kadbix MUST validate header field lengths, MUST treat trailing data, missing
  terminators and empty stream start bytes as damage, and MUST NOT save over a file that was
  read through a lenient fallback without telling the user.

### F-L7. Tags written with "," instead of KeePass's ";"
- **Evidence.** `Packages/KDBXXML/Sources/KDBXXML/DocumentWriter.swift:239`, 255; acknowledged in
  KeeForge's own round-trip test comment.
- **Lesson.** Kadbix MUST write tags in the separator KeePass 2.62 writes (verify) and read
  both.

### F-L8. No size limit on key files; AutoFill pre-flight covers only Argon2 memory
- **Evidence.** Key files are read whole with no cap (no limit found by search); the AutoFill
  memory check only counts the Argon2 memory parameter
  (`KeeForge/Services/AutoFill/AutoFillMemoryLimit.swift:50-68`); AES-KDF time is not bounded
  in the extension.
- **Failure scenario.** Picking a large file as a key file, or a high AES-KDF round count,
  gets the AutoFill extension killed by the system with no message.
- **Lesson.** Kadbix MUST bound key-file size, and MUST estimate KDF time and memory before
  running it in the AutoFill extension, offering a clear fallback to the main app.

---

## Not a finding (checked and found sound)
- HMAC and header-hash comparisons are constant time and happen before decryption
  (`KDBXContainer.swift:208-223`, 400, 436-443).
- Master seed, IV, inner stream key and KDF salt are regenerated with the system CSPRNG on
  every save, so no IV/nonce reuse (`KDBXContainerWriter.swift:95-100`, 206-213 of the file's
  random helper).
- Header fields and block lengths are bounded by the remaining input, so length fields cannot
  trigger huge allocations (`DataReader.swift:39-46`); decompression is capped at 256 MiB.
- Keychain: quick-unlock items use "when unlocked, this device only" with a
  current-biometry-set access control (Apple Watch also allowed on macOS), no sync
  (`KeeForge/Services/Security/KeychainService.swift:16-22`, 122-154). Cloud tokens use "after
  first unlock, this device only" (`KeeForge/Services/Cloud/CloudTokenStore.swift:13`).
- No logging of secrets found; the AutoFill breadcrumb log is debug-only
  (`KeeForge/Services/AutoFill/AutoFillDiagnostics.swift:1-20`).

## Things KeeForge does well (observable behaviour worth matching)
1. **Fail-early hostile-header handling.** It checks the header hash before running the KDF,
   validates Argon2 parameters against format limits and a per-context resource budget before
   allocating, and pre-flights the AutoFill extension's real memory budget so it refuses with a
   message instead of being killed.
2. **Crash-safe, conflict-aware saving.** It writes to a staged file, replaces atomically under
   file coordination, refuses to overwrite if the target's SHA-512 changed since it was opened
   (compare-and-swap), reads the installed bytes back, syncs the directory, and keeps a backup
   of the previous version.
3. **Faithful round-trip of what it does not understand.** Unknown XML elements, unknown header
   and inner-header fields, the binary pool bytes and the protected flag of each field are kept
   in position and written back.
4. **Secrets sealed at rest in memory.** Passwords, TOTP secrets and passkey private keys are
   held encrypted under a per-session key and only decrypted at the moment of use; key buffers
   it owns are zeroed with a non-elidable wipe.
5. **Fast re-unlock without weakening the KDF.** A cached KDF output is bound (HMAC under the
   composite key) to the exact KDF parameters of one file version, stored behind biometrics,
   and automatically useless after the next save because the salt rotates.

---

## Candidates for private disclosure to KeeForge (owner decides; do not contact)
KeeForge asks for reports through GitHub private vulnerability reporting (`SECURITY.md`).
None of the following is a remote or key-recovery vulnerability; they are listed because they
affect confidentiality or integrity of user secrets.
1. **F-M2 (old-key backups survive rekey).** Confidentiality: rotating a leaked master password
   does not protect older copies kept by the app and included in device backups. Evidence as
   above. Needs confirmation that no purge exists on rekey.
2. **F-H2 (3.1 inner-stream desync).** Integrity of displayed/autofilled secrets: wrong
   passwords shown and filled without error for 3.1 files with protected pool items. Needs a
   reproducing file before reporting.
3. **F-L1 (plaintext protected values kept in unknown fragments for the session).** Contradicts
   KeeForge's stated design of sealing secrets in memory. Low impact.
F-H1 (TOTP data loss) is a data-loss bug rather than a vulnerability; an ordinary bug report
would be appropriate if the owner wishes.
