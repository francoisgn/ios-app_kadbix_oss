# Derived facts: KDBX gaps (dirty-room output)

- Source audited: KeeForge (GPL-3.0), https://github.com/KeeForge/KeeForge
- Commit: `132966fadfe6ae0c7a083ec7c4933822b65ed79e` (2026-11-30)
- Auditor: dirty-room agent. This file holds FACTS and BEHAVIOUR only, written in my own
  words. No KeeForge code, structure, identifiers, comments or test data are reproduced. Paths
  are cited as evidence only; clean-room authors must not open them.
- Rule: where a fact is also in the official spec (keepass.info/help/kb/kdbx.html, the
  "KDBX 4" page, and keepass.info/help/base/keys.html for key files), the official text wins.
  Every fact below must be confirmed black-box against files written by KeePass 2.62 before
  Kadbix relies on it.
- Confidence scale: **high** (behaviour read directly, consistent with spec or with other
  implementations I know of), **medium** (read directly, but KeeForge is lenient or does not
  produce the artefact itself, so their behaviour is weak evidence of what KeePass writes),
  **low** (inferred, or KeeForge does not implement it).

How to get KeePass 2.62 reference files (used in every "verify" line):
- KDBX 4.x: create a database in KeePass 2.62 (Database settings > Security selects the cipher
  and the KDF; ChaCha20 and AES-KDF are both selectable).
- KDBX 3.1: KeePass 2.62 still saves 3.1 when nothing needs 4.x (AES-KDF, no 4.x features).
  The "KeePass KDBX (2.34)" export format also writes 3.1. Confirm which one you got from the
  version bytes (offset 8..11) before using the file.
- Keep a fixed password and record the plaintext you typed, so decrypted XML can be compared.
- Kadbix's verification harness should be a separate, minimal decoder written from the spec
  (or a Python script using only hashlib / a standard AES and ChaCha20 primitive), not Kadbix
  itself, so a shared misunderstanding cannot pass.

---

## G1. KDBX 3.1

### G1.1 Signature and version
- **Fact.** The file starts with two little-endian 32-bit signatures (0x9AA2D903 then
  0xB54BFB67), then a 16-bit minor version, then a 16-bit major version (both little-endian).
  KDBX 3.1 is major 3, minor 1. KeeForge accepts major 3 only when minor is 1 and any minor for
  major 4.
- **Evidence.** `Packages/KDBXKit/Sources/KDBXKit/KDBXContainer.swift:265-298`.
- **Official spec.** Signatures and the 4.x version are in the official page; the 3.1 numbers
  are not detailed there.
- **Confidence.** High.
- **Verify.** Hex-dump the first 12 bytes of a KeePass 2.62 3.1 file: expect
  `03 D9 A2 9A 67 FB 4B B5 01 00 03 00`.

### G1.2 Outer header fields (3.1)
- **Fact.** After the version, a sequence of fields, each: 1-byte field ID, then a
  **16-bit** little-endian length (KDBX 4 uses 32-bit here), then that many bytes. The list
  ends with field ID 0, whose data (KeePass writes CR LF CR LF, 4 bytes) is skipped. IDs:
  0 end of header; 1 comment (ignored); 2 cipher UUID (16 bytes); 3 compression flags
  (32-bit LE integer: 0 none, 1 GZip); 4 master seed (32 bytes); 5 transform seed (AES-KDF
  seed, 32 bytes); 6 transform rounds (64-bit LE integer); 7 encryption IV (16 bytes for AES
  and Twofish); **8 protected stream key (32 bytes)**; **9 stream start bytes (32 bytes)**;
  **10 inner random stream ID (32-bit LE integer; 2 = Salsa20)**. Unknown IDs are skipped.
  KeeForge reads integer fields from the first bytes of a field that is longer than needed,
  and does not check any of the byte lengths; the lengths listed are what KeePass writes, not
  something KeeForge enforces.
- **Evidence.** IDs: `Packages/KDBXKit/Sources/KDBXKit/KDBXContainer+KDBX3.swift:8-19`;
  16-bit length: same file line 31; unknown fields skipped: lines 57-58; lenient integer read:
  `Packages/KDBXKit/Sources/KDBXKit/DataReader.swift:31-37`.
- **Official spec.** Not detailed on the KDBX 4 page (it only lists which 3.1 fields were
  removed in 4). Treat lengths as unconfirmed until checked.
- **Confidence.** High for IDs and the 16-bit length; medium for the byte lengths (from my
  knowledge of KeePass, not from KeeForge).
- **Verify.** Walk the header of a KeePass 2.62 3.1 file with the 1+2+n rule; the walk must
  land exactly on the end field. Record each field's length. Field 8 and 9 should be 32 bytes,
  field 10 should be 4 bytes holding 2.

### G1.3 What follows the header (3.1)
- **Fact.** Everything after the end-of-header field is one ciphertext (AES-256-CBC or
  Twofish-256-CBC with PKCS#7 padding; ChaCha20 is not a 3.1 outer cipher). There is no header
  hash or HMAC between the header and the ciphertext in 3.1. Key schedule: master key =
  SHA-256(master seed || transformed key). After decryption, the plaintext must start with the
  32 bytes of header field 9 (stream start bytes); this is the only check that the key is
  right. A wrong key usually shows up first as invalid padding; KeeForge reports both the same
  way ("wrong key or damaged").
- **Evidence.** `KDBXContainer+KDBX3.swift:64-101` (decrypt, then compare prefix at 90-94);
  master key derivation `KDBXContainer.swift:360-376`; ChaCha20 excluded from 3.1
  `KDBXOuterCipher.swift:45-47`.
- **Confidence.** High.
- **Verify.** Decrypt a KeePass 2.62 3.1 file with your harness; the first 32 plaintext bytes
  must equal field 9. Then flip one byte of field 9 in a copy: the file must be rejected.

### G1.4 Hashed block stream (3.1)
- **Fact.** The plaintext after the 32 stream start bytes is a sequence of blocks. Each block:
  32-bit LE block index (0, 1, 2, ... strictly in sequence), 32-byte SHA-256 of the block data,
  32-bit LE signed data length, then the data. The stream ends with a block whose length is 0
  and whose hash field is 32 zero bytes (not the SHA-256 of the empty string). The data of all
  blocks, concatenated, is the (possibly GZip-compressed) XML. The block hash is unkeyed: it
  detects damage, not tampering.
- **Evidence.** `KDBXContainer+KDBX3.swift:103-127` (index check 109, zero hash for the last
  block 117).
- **Block size written.** KeeForge never writes 3.1, so it gives no evidence. KeePass's own
  writer uses 1 MiB (1,048,576-byte) blocks as far as I know; confidence low until checked.
- **Confidence.** High for the layout; low for the block size.
- **Verify.** Parse the stream of a KeePass 2.62 3.1 file that is larger than 1 MiB
  uncompressed (add a big attachment, turn compression off): record the size of block 0 and
  confirm the terminator is length 0 with an all-zero hash.

### G1.5 Inner random stream (3.1)
- **Fact.** Protected XML values are XORed with a Salsa20 keystream: key = SHA-256 of header
  field 8; 8-byte nonce = E8 30 09 4B 97 20 5D 2A; 20 rounds (10 double rounds); 64-bit block
  counter starting at 0; the keystream is one continuous stream across all protected values in
  document order (see G10). Stream ID 0 means no masking; ID 1 (an RC4 variant) is not
  supported by KeeForge.
- **Evidence.** `Packages/KDBXKit/Sources/KDBXKit/KDBXInnerStream.swift:37-58` and 91-121.
- **Official spec.** The Salsa20 nonce is not on the KDBX 4 page; ChaCha20 (KDBX 4) is.
- **Confidence.** High (the nonce constant is well known across implementations).
- **Verify.** Decode the first protected value (normally the first entry's Password) of a
  KeePass 2.62 3.1 file and compare with the password you typed.

### G1.6 Header hash in Meta (3.1)
- **Fact.** A 3.1 file carries `Meta/HeaderHash`: Base64 of SHA-256 over the header bytes
  from the first signature byte through the end of the end-of-header field (its 4 data bytes
  included). KeePass checks it when present. KeeForge records exactly that byte range but
  **never checks the hash** (it keeps the element as unknown XML).
- **Evidence.** Range: `KDBXContainer+KDBX3.swift:36`. No check anywhere: a search for the
  element name only finds the element-order table
  `Packages/KDBXXML/Sources/KDBXXML/ChildOrder.swift:10` and a test fixture.
- **Confidence.** Medium (range read from KeeForge; the check itself is from my knowledge of
  KeePass).
- **Verify.** In a KeePass 2.62 3.1 file, compute SHA-256 of bytes [0, end of header] and
  compare with the decoded Meta/HeaderHash. Then patch an unused/ignorable header byte (e.g.
  add a comment field, ID 1) in a copy and confirm KeePass 2.62 refuses the copy.

### G1.7 Timestamps in 3.1 XML
- **Fact.** 3.1 stores times as text in ISO 8601 UTC, in the form year-month-day "T"
  hour:minute:second "Z" (no fraction, no offset). KDBX 4 stores Base64 of a little-endian
  signed 64-bit count of seconds since 0001-01-01 00:00:00 UTC. KeeForge reads both: a 12-char
  string that Base64-decodes to 8 bytes is the binary form; anything else is parsed as ISO 8601
  with or without fractional seconds. It always writes the binary form (it writes only 4.x).
  The offset between 0001-01-01 and 2001-01-01 is 730,485 days (63,113,904,000 seconds).
- **Evidence.** `Packages/KDBXXML/Sources/KDBXXML/KDBXValueEncoding.swift:21-73`.
- **Official spec.** The KDBX 4 binary time form is on the official page.
- **Confidence.** High for the 4.x form; medium for the exact 3.1 text form.
- **Verify.** Read `Times/CreationTime` of a new entry in a KeePass 2.62 3.1 file and in a 4.x
  file created at the same minute; both must decode to the same instant.

### G1.8 3.1 attachments (gap KeeForge leaves open)
- **Fact.** In 3.1, attachments live in `Meta/Binaries/Binary` (attribute `ID`, optional
  `Compressed="True"` meaning GZip, optional `Protected="True"` meaning inner-stream masked) and
  entries reference them with `Binary/Value Ref="n"`. KeeForge does **not** read this pool: 3.1
  attachments are invisible, and a protected pool item would not be unmasked (see flaw F-H2).
- **Evidence.** Pool only built from the KDBX 4 inner header:
  `KeeForge/Models/Attachment.swift:23-70`; the reader only unmasks elements named `Value`:
  `Packages/KDBXXML/Sources/KDBXXML/DocumentReader.swift:69-81`.
- **Confidence.** Medium (attribute names from my knowledge of KeePass; KeeForge only proves
  the gap).
- **Verify.** Attach a file in KeePass 2.62, export as KDBX (2.34), decrypt, inspect Meta.

---

## G2. AES-KDF

- **Fact.** Input: the 32-byte composite key. Key: the 32-byte seed (3.1 header field 5, or
  KDBX 4 KDF parameter `S`). Each round encrypts the 32 bytes as two independent 16-byte
  blocks with AES-256 in ECB mode (no IV, no padding, no chaining between the halves); the
  output of a round is the input of the next. After `R` rounds (3.1 field 6, or KDBX 4
  parameter `R`, unsigned 64-bit), the transformed key is SHA-256 of the 32-byte result.
  KDF UUID: C9 D9 F3 9A 62 8A 44 60 BF 74 0D 08 C1 8A 4F EA.
- **KeeForge limits (not part of the format).** Rounds must be 1..100,000,000; more is
  refused. A missing `R` reads as 0 and is then refused.
- **Evidence.** `Packages/KDBXKit/Sources/KDBXKit/KDBXKeyDerivation.swift:229-284` (ECB at 243,
  loop 264, final SHA-256 283); limit 76 and 171-172; parameter names 85-93; UUID 21-23.
- **Official spec.** UUID and parameter names are on the official page. The round function is
  described in KeePass's security help in prose.
- **Confidence.** High.
- **Verify.** Create a KeePass 2.62 4.x file with AES-KDF and, say, 60,000 rounds; derive with
  your harness and check the header HMAC (G7 key schedule). Repeat with a 3.1 file and check
  the stream start bytes. Also test a file with more than 100 million rounds: KeePass opens
  it; Kadbix must too (KeeForge cannot).

### G2.1 Composite key (context for G2/G3)
- **Fact.** Composite key = SHA-256 of the concatenation of the components present, in order:
  SHA-256(UTF-8 password), then the 32-byte key-file key. KeeForge treats an empty password
  string as "no password" and contributes nothing for it.
- **Evidence.** `Packages/KDBXKit/Sources/KDBXKit/KDBXCrypto.swift:21-63` (skip at 57).
- **Caution.** KeePass distinguishes "no password component" from "an empty password", which
  contributes SHA-256 of zero bytes; KeePassXC retries with an empty password for that reason.
  KeeForge cannot open such a file (see F-M6). Confidence for KeePass's behaviour: medium.
- **Verify.** In KeePass 2.62, create a database with the master-password box ticked and the
  password empty, plus a key file. Kadbix must open it only when it adds SHA-256("") .

---

## G3. Key files

### G3.1 Selection rules
- **Fact.** KeeForge tries, in order: (1) file exactly 32 bytes: the bytes are the key;
  (2) file exactly 64 bytes that are all hex digits: decoded to 32 bytes; (3) XML key file
  (detected if the first 256 bytes contain an XML declaration or the root element name);
  (4) anything else: SHA-256 of the whole file. An empty file is an error. KeePass 2.x tries
  XML first and then the 32/64/hash rules; for real files the outcome is the same.
- **Evidence.** `Packages/KDBXKit/Sources/KDBXKit/KDBXKeyFile.swift:20-34`, hex 43-52, XML
  detection 54-75.
- **Official spec.** keepass.info/help/base/keys.html describes the formats; it wins.
- **Confidence.** High.
- **Verify.** Create key files of each kind with KeePass 2.62 (it generates XML 2.0); for the
  32-byte, 64-hex and arbitrary-file cases create the files yourself and register them as the
  key in KeePass 2.62, then check Kadbix opens each database.
- **Hex parsing pitfall (KeeForge bug).** KeeForge's hex decoder accepts a leading `+`, and
  `-0`, in a byte pair (because of the integer parser it uses), so some 64-byte files that are
  not pure hex are decoded instead of hashed. Kadbix must accept only `0-9a-fA-F`.
  (Confirmed by running the same integer parse in Swift 6.) See F-L4.

### G3.2 XML key file layout
- **Fact.** Root `KeyFile`, containing `Meta/Version` and `Key/Data`. Version text decides the
  format by its major number: "1.x" (or missing, in KeeForge) means `Data` holds Base64 of the
  32-byte key; "2.x" means `Data` holds the key as hex. Any other major version is an error
  (KeeForge refuses rather than falling back to hashing the file).
  - Version 1.0: Base64 text, surrounding whitespace trimmed; must decode to exactly 32 bytes
    in KeeForge (unverified whether KeePass requires 32).
  - Version 2.0: hex text; **all whitespace inside is removed** before decoding (KeePass
    writes the 64 hex digits in groups of 8 separated by spaces, broken over two lines after 16
    bytes, uppercase). Must decode to 32 bytes.
  - `Hash` attribute on `Data` (2.0 only): hex of the **first 4 bytes of SHA-256 of the 32-byte
    key** (8 hex digits, uppercase when KeePass writes it). A mismatch is an error, not a
    fallback. KeeForge compares only as many bytes as the attribute holds, so an empty `Hash`
    passes (lenient; see F-L5). If the attribute is absent, no check.
  - An XML file that parses but has no `Key/Data` is treated as an arbitrary file (hashed).
- **Evidence.** `KDBXKeyFile.swift:54-123` (version switch 71, v1 83-90, v2 92-109, partial
  prefix compare 103, parser callbacks 139-176); generated layout
  `Packages/KDBXKit/Sources/KDBXKit/KDBXKeyFile+Generate.swift:12-43` (hash prefix of 4 bytes
  at 30, line break after 16 bytes at 35).
- **Official spec.** keys.html documents the 2.0 format and the 4-byte hash. It wins.
- **Confidence.** High for 2.0; medium for 1.0.
- **Verify.** Generate a key file with KeePass 2.62 (Create new key file), check the Hash
  against SHA-256 of the decoded key, reformat its whitespace and confirm KeePass still opens
  with it. For 1.0, use an old key file (KeePass 2.0-2.46 wrote 1.0) or hand-write one and
  register it in KeePass 2.62 to see whether non-32-byte Base64 is accepted.

---

## G7. ChaCha20 outer cipher (KDBX 4)

- **Fact.** Cipher UUID D6 03 8A 2B 8B 6F 4C B5 A5 24 33 9A 31 DB B5 9A. Key = the 32-byte
  master key SHA-256(master seed || transformed key). Nonce = the 12-byte encryption IV header
  field (ID 7). It is the RFC 7539/8439 variant: 32-bit block counter in state word 12,
  **starting at 0**, nonce in words 13-15, little-endian words, 20 rounds. No padding,
  ciphertext length equals plaintext length. No AEAD: integrity comes from the HMAC block
  stream. KeeForge generates a fresh random 12-byte IV and a fresh 32-byte master seed on every
  save, so a (key, nonce) pair never repeats.
- **Inner stream variant (ID 3).** Key and nonce come from SHA-512 of the inner random stream
  key (inner header field 2, 64 random bytes when KeeForge writes): first 32 bytes are the
  key, next 12 bytes the nonce; counter starts at 0; one continuous keystream.
- **Evidence.** UUID `KDBXOuterCipher.swift:20-22`, IV length 37-41; keystream
  `Packages/KDBXKit/Sources/KDBXKit/KDBXCrypto.swift:172-262` (counter 0 at 177, nonce words
  196-200); inner variant `KDBXInnerStream.swift:60-65`; fresh values per save
  `Packages/KDBXKit/Sources/KDBXKit/KDBXContainerWriter.swift:95-100`.
- **Official spec.** The official page gives the cipher UUID, the 12-byte IV and the SHA-512
  derivation for the inner stream. The initial counter value is the gap; 0 is what every
  interoperable implementation I know of uses.
- **Confidence.** High.
- **Verify.** Create a ChaCha20 file in KeePass 2.62. Decrypt with counter 0: the plaintext
  must start with inner header field ID 0x01 followed by length 4 (if uncompressed) or with
  the GZip magic 1F 8B (if compressed). With counter 1 it will not.

### G7.1 KDBX 4 key schedule and framing (context)
- **Fact.** HMAC base key = SHA-512(master seed || transformed key || one byte 0x01). Block
  key for block i = SHA-512(i as 64-bit LE || base key). The header is followed by SHA-256 of
  the header bytes, then HMAC-SHA-256 of the header bytes under the block key for index
  2^64-1. Then blocks: 32-byte HMAC, 32-bit LE length, data; the HMAC covers (64-bit LE index
  || 32-bit LE length || data). The stream ends with an empty block that still carries a valid
  HMAC. KeeForge checks the header hash, then the header HMAC (constant time), then every block
  HMAC, all before decrypting.
- **Block size written.** 1 MiB (1,048,576 bytes) per block; the last data block is shorter.
- **Evidence.** `KDBXContainer.swift:208-223`, 360-427; writer block size
  `KDBXContainerWriter.swift:47` and framing 187-204.
- **Official spec.** All of this is on the official page.
- **Confidence.** High.
- **Verify.** Parse a KeePass 2.62 4.x file of more than 1 MiB and record its block sizes.

---

## G10. Which XML values are inner-stream protected, and in what order

- **Fact.** Any element named `Value` whose `Protected` attribute is "True" (KeeForge compares
  case-insensitively) holds Base64 of (UTF-8 plaintext XOR keystream). The keystream is
  consumed by every such value **in document order**, wherever it is: entry strings, strings
  inside `History` entries, and any unknown element the reader does not model. An empty
  protected value consumes no keystream. Whitespace around the Base64 is ignored on read.
  Consequence: a reader must unmask every protected value, including ones it does not
  understand, or every later value decodes to garbage.
- **What gets protected on write by KeeForge.** Password is always written protected. Title,
  UserName, URL, Notes and custom strings are written protected only if they were protected in
  the source file (per field), or, for new fields, if the user asked; new passkey fields
  (credential ID, private key, user handle) and a newly enrolled `otp` URI are protected; a
  KeePass-native TOTP secret is protected, its period/length/algorithm are not.
  KeeForge ignores `Meta/MemoryProtection` for new entries (see F-L3).
- **KDBX 4 attachments** are not in the XML; they live in the inner header (field 3, first
  byte a flags byte, bit 0 = "protect in memory", rest raw bytes) and are not stream-masked.
- **KDBX 3.1 pool attachments** (`Meta/Binaries/Binary` with `Protected="True"`) are also
  masked by the stream in KeePass and come first in document order. KeeForge does not handle
  this (F-H2).
- **Evidence.** Reader `Packages/KDBXXML/Sources/KDBXXML/DocumentReader.swift:66-90`; writer
  `Packages/KDBXXML/Sources/KDBXXML/DocumentWriter.swift:119-123` and 176-193 (unknown
  fragments re-masked in output order); KeeForge's protection choices
  `KeeForge/Models/KDBXWriter.swift:169-221`; inner-header flags
  `KeeForge/Models/Attachment.swift:23-70`.
- **Official spec.** The official page states the inner header binary flags and that
  protected values use the inner stream; document-order consumption is implied, not spelled
  out.
- **Confidence.** High.
- **Verify.** In KeePass 2.62, make an entry with two history versions, a protected custom
  string and protected Notes (Database settings > Security > memory protection). Decode all
  protected values with one continuous keystream in document order; all must match what you
  typed. Then test a 3.1 export with a protected attachment if KeePass offers one (unverified
  whether KeePass 2.62 ever protects attachments).

---

## G11. TOTP field names and formats (as KeeForge reads/writes them)

Read, in this order of precedence (the first one that yields a configuration wins):
1. String `otp` whose value starts with `otpauth://` (KeePassXC convention; RFC-like URI with
   `secret` Base32, `period`, `digits`, `algorithm` SHA1/SHA256/SHA512).
   Evidence `KeeForge/Models/KDBXParser.swift:183-185`, 360-369.
2. KeePass 2.x native fields: secret in one of `TimeOtp-Secret` (UTF-8 text),
   `TimeOtp-Secret-Hex`, `TimeOtp-Secret-Base32`, `TimeOtp-Secret-Base64` (the first non-empty
   in that order); `TimeOtp-Length` (digits, default 6), `TimeOtp-Period` (seconds, default 30),
   `TimeOtp-Algorithm` with exact values `HMAC-SHA-1`, `HMAC-SHA-256`, `HMAC-SHA-512`
   (KeeForge also accepts `SHA1`/`SHA256`/`SHA512`; default SHA-1).
   Evidence `KDBXParser.swift:188-203`; names `KeeForge/Models/Entry.swift:287-292`;
   algorithm names `Packages/OneTimeCodes/Sources/OneTimeCodes/TOTPAlgorithm.swift:10-29`.
   KeePass also defines HOTP fields (`HmacOtp-Secret*`, `HmacOtp-Counter`); KeeForge leaves
   them untouched as ordinary strings.
3. Legacy KeePassXC: `TOTP Seed` (Base32) and `TOTP Settings` ("period;digits"; KeePassXC
   uses "S" as the digits value for Steam codes, which KeeForge does not understand).
   Evidence `KDBXParser.swift:205-212`.
4. KeeOTP: a string `otp`, `OTP` or `Otp` holding a URL query such as
   `key=…&type=TOTP&step=30&size=6&encoding=Base32&otpHashMode=SHA1`; only `key` is required;
   `type` other than TOTP is refused; `size` must be 6 or 8; encodings Base32 (default),
   base64, hex, utf8. Evidence `KDBXParser.swift:214-262`.
- Sanitising: period ≤ 0 becomes 30; digits outside 1..9 become 6 (`KDBXParser.swift:372-384`).
- Write: the source format is written back where KeeForge can (otp URI unchanged; KeeOTP query
  unchanged; native fields written as the secret field plus all three of Period, Length,
  Algorithm). Legacy `TOTP Seed`/`TOTP Settings` are rewritten as native `TimeOtp-*` fields.
  `KeeForge/Models/KDBXWriter.swift:181-202`. This loses data in several cases (F-H1).
- **Official spec.** KeePass documents the `TimeOtp-*`/`HmacOtp-*` names and values in its
  placeholders help page (keepass.info/help/base/placeholders.html#otp). It wins.
- **Confidence.** High for what KeeForge does; KeePass names medium until checked.
- **Verify.** In KeePass 2.62 use Entry > Other data > OTP generator settings for each secret
  encoding, length 8, period 60 and each algorithm; read the resulting string names/values in
  the decrypted XML.

## G12. Passkeys (KeePassXC convention, read and written by KeeForge)

- **Fact.** Entry strings: `KPEX_PASSKEY_CREDENTIAL_ID` (Base64url, no padding, of the
  credential ID), `KPEX_PASSKEY_PRIVATE_KEY_PEM` (PEM of an ECDSA P-256 private key; KeeForge
  writes PKCS#8 "BEGIN PRIVATE KEY" and also reads SEC1 "BEGIN EC PRIVATE KEY"),
  `KPEX_PASSKEY_RELYING_PARTY` (RP ID, e.g. a domain), `KPEX_PASSKEY_USERNAME`,
  `KPEX_PASSKEY_USER_HANDLE` (Base64url of the user handle). Fallbacks read for older writers:
  `KPEX_PASSKEY_GENERATED_USER_ID` for the credential ID and `KPXC_PASSKEY_USERNAME` for the
  username. All five must be non-empty for the entry to count as a passkey. On creation the
  credential ID, private key and user handle are written protected; the entry URL is set to
  "https://" plus the RP ID. The signature counter is always 0; assertion flags are UP, UV,
  BE, BS; registration adds AT. Only P-256 (ES256) keys are supported.
- **Evidence.** `KeeForge/Models/PasskeyCredential.swift:40-125`;
  `AutoFillExtension/CredentialProviderCoordinator.swift:2507-2522`;
  `KeeForge/Services/Security/PasskeyCrypto.swift:15-45`, 105-181.
- **Official spec.** None (not a KeePass feature). KeePassXC's source/docs are the reference.
- **Confidence.** High for what KeeForge does; medium that it matches KeePassXC exactly.
- **Verify.** KeePass 2.62 has no passkeys, so verify against a KeePassXC-created passkey entry
  instead, and check that KeePass 2.62 round-trips those strings untouched.

---

## Other facts

### GZip
- **Fact.** Compression flag 1 means GZip (RFC 1952 wrapper). In KDBX 4 the compressed data is
  the inner header **and** the XML together; in 3.1 it is the XML inside the hashed block
  stream. KeeForge writes a single GZip member at zlib's default level. On read it accepts
  GZip, then zlib, then raw deflate, and also tolerates producers that compress only the XML
  after an uncompressed inner header; it caps decompressed output at 256 MiB.
- **Evidence.** `Packages/KDBXKit/Sources/KDBXKit/Gzip.swift:9-46`;
  `KDBXContainer.swift:41-43`, 225-256.
- **Official spec.** The official page says inner header + XML are compressed together.
- **Confidence.** High.
- **Verify.** Decrypt a compressed KeePass 2.62 4.x file: the plaintext begins with 1F 8B.

### KDBX 4 header details worth recording
- Outer header field lengths are 32-bit LE. Outer IDs: 2 cipher, 3 compression, 4 master
  seed, 7 IV, 11 KDF parameters (VariantMap), 12 public custom data (KeeForge keeps it as an
  unknown field and writes it back). Inner header IDs: 1 stream ID, 2 stream key, 3 binary,
  0 end. VariantMap: version 0x0100 (reject a higher major byte), entries of type byte, 32-bit
  key length, key, 32-bit value length, value, terminated by type 0; types 0x04 UInt32, 0x05
  UInt64, 0x08 bool, 0x0C Int32, 0x0D Int64, 0x18 string, 0x42 bytes. Argon2 parameters: `S`
  salt, `P` parallelism (UInt32), `M` memory in bytes (UInt64), `I` iterations (UInt64), `V`
  version (0x10 or 0x13). All on the official page.
- Evidence `KDBXContainer.swift:268-355`; `Packages/KDBXKit/Sources/KDBXKit/KDBXVariantMap.swift:59-160`.

### How KeeForge decides 4.0 vs 4.1 on write
- **Fact.** It only writes 4.x. Minor version = the larger of the file's existing minor and
  the minimum the content needs (never a downgrade). 4.1 is needed when a group has a `Tags`
  element, any group or entry has `PreviousParentGroup`, or a custom icon has a `Name` or
  `LastModificationTime`. A new file starts at 4.0 unless one of those is present.
- **Evidence.** `KeeForge/Models/KDBXWriter.swift:223-236`;
  `Packages/KDBXKit/Sources/KDBXKit/KDBXContainerWriter.swift:57-76`.
- **Official spec.** The official page lists the 4.1 additions (also entry `QualityCheck`,
  timestamps on custom data items). Use the official list; KeeForge's is shorter but safe
  because it never downgrades.
- **Verify.** Save in KeePass 2.62 with and without group tags; read the minor version.

### Tags separator
- KeeForge writes tags joined by "," and reads "," or ";". KeePass writes ";" (KeeForge's own
  tests say so). `Packages/KDBXXML/Sources/KDBXXML/KDBXDocument.swift:183`,
  `DocumentWriter.swift:239`, 255. Kadbix should write ";" (verify with KeePass 2.62).

### Unknown-element and unknown-field preservation
- **Fact.** KeeForge keeps every XML element it does not model, at its position counted in
  typed siblings, inside Meta, Root, Group, Entry, Times and History, and re-emits it on save.
  Kept fragments are canonicalised (self-closing tags become paired, attributes sorted and
  double-quoted, text re-escaped), so bytes change but content survives. Protected values
  inside kept fragments are unmasked on read and re-masked on write. Unknown outer and inner
  header fields are written back (inner ones between the stream fields and the binary pool).
  Only four Meta children are modelled; everything else in Meta (MemoryProtection, CustomData,
  CustomIcons, etc.) is kept opaque.
- **Evidence.** `Packages/KDBXXML/Sources/KDBXXML/DocumentReader.swift:129-288`;
  `Packages/KDBXXML/Sources/KDBXXML/OpaqueXMLNodes.swift:1-30`;
  `KDBXContainerWriter.swift:141-178`.
- **Confidence.** High.
- **Verify.** Add a plugin-style custom element and a CustomData item in KeePass 2.62, save in
  Kadbix, reopen in KeePass 2.62 and diff the decrypted XML.

### Hardware key challenge-response (KeePassXC extension, for completeness)
- Challenge = the KDF salt/seed, padded to 64 bytes with bytes equal to the pad length;
  YubiKey HMAC-SHA1 response; composite = SHA-256(pre-hash components || SHA-256(response)).
  `KeeForge/Models/HardwareKey.swift:46-85`. Not a KeePass 2.62 feature; verify against
  KeePassXC.
