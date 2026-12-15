# Fixtures written by KeePass 2.62 (black box, LOT-011)

Generated on 2026-12-03 in a Linux cloud session (Ubuntu 24.04, Mono 6.8.0.105 from apt) with **KeePass 2.62**, the
official portable `KeePass-2.62.zip` from SourceForge (`downloads.sourceforge.net/project/keepass/KeePass 2.x/2.62/`),
SHA-256 `49b008e4ca9e9db9cb22e1173ec0f7676235b5309d7b47213cf81010cd1bbeed`, equal to the hash published on
https://keepass.info/integrity.html (2 903 148 bytes). `PwDefs.VersionString` reports `2.62`. ADR 0002 §1: files
produced by the reference application, analysed as bytes. **Synthetic data, throwaway credentials.** Password of every
file: `kadbix-fixture-1` (`../vectors/composite-key.json`). No KeePass binary is committed.

## How they were made (`generate.sh`)
1. `generate.cs.txt` is **our own C# program** (MPL-2.0, `.txt` so SwiftPM treats it as data) compiled with `mcs`
   against the official `KeePass.exe`. It calls KeePassLib's public API as a black box: `PwDatabase.New`/`Save`,
   `CompositeKey` with `KcpPassword` (and `KcpKeyFile`), `DataCipherUuid`, `KdfParameters` from `AesKdf`/`Argon2Kdf`
   (`GetDefaultParameters`, then rounds or iterations, memory, parallelism, version, and `Randomize` for the salt),
   `Compression`, `PwGroup`/`PwEntry`/`ProtectedString`/`ProtectedBinary`, `PwEntry.CreateBackup` for the history
   item, `Tags`, `QualityCheck`, `PwCustomIcon` with a name. **KeePass serialises, encrypts and writes every byte.**
   Clean room (ADR 0002/0007): the API was learnt from keepass.info's developer pages (plugin development, KPScript,
   kdbx_4.1.html "For Plugin Developers") and from the names and signatures of public types and members only, listed
   by two small throwaway C# programs of ours using System.Reflection (`Assembly.GetExportedTypes`, then
   `GetConstructors`/`GetMembers` with `BindingFlags.Public`: no method body, no IL, no private member). No IDE, no
   `monop`, no decompiler, no IL viewer or disassembler was used, and no KeePass source was read.
2. Content (identical to `../pykeepass/MANIFEST.md`): groups Root › Banking › Nested; "Sample login" (URL, Unicode
   notes, tags `web`, `sample`, protected `Recovery code` and `otp`, attachment `note.txt`); "KeePass TOTP fields"
   (`TimeOtp-*` fields, one history item holding the first password); Banking › "Empty password entry". The 4.1
   files add group tags `finance`, `sample` on Banking, `QualityCheck` off on "Sample login" and a custom icon named
   "Kadbix fixture icon" (1×1 PNG) used by Banking. KDF cost is low on purpose.
3. `generate.exe inspect`: **KeePass re-opens each file** (a second, independent load) and reports the cipher, the
   KDF and its parameters and the compression it read, and writes its own plain XML export (`KdbxFormat.PlainXml`).
4. `manifest.py` writes `../vectors/keepass-2.62.json` from those reports and exports, and from its own walk of the
   bytes (version, header fields 2 and 3, HMAC blocks, trailing bytes, SHA-256), reusing the byte walk and the tree
   reader of `../keepassxc-2.7.10/manifest.py`. For the five AES-KDF files it also derives the keys and decrypts the
   payload itself (Python `cryptography`; AES-256-CBC, and ChaCha20 with block counter 0) to read the inner random
   stream ID. The content records (fields with their protection, history, tags, `note.txt`) come from KeePass's export
   of the first file; `manifest.py` fails unless every file's export holds exactly the same content and that content
   equals the pykeepass set's (`../vectors/xml-model.json`). Nothing comes from KDBXKit.

## Observed (black box)
- **Version (G8)**: KeePass 2.62 writes **KDBX 4.1** when a 4.1 feature is present and **4.0** otherwise, and
  **never 3.1**: AES-KDF + AES with no 4.x feature (`kdbx40-aeskdf-aes`), and even an empty database with AES-KDF + AES
  and no compression (`generate.exe probe`), are 4.0. kdbx_4.html's "migration phase" (3.1 while AES-KDF is selected,
  KeePass 2.35) no longer applies; no KeePass 3.1 file could be made with 2.62.
- **Inner random stream (#66, G19)**: ID 3 (ChaCha20) in every file (decrypted independently for the five AES-KDF
  files, through KDBXKit for all 18 that open).
- **Trailing bytes (#62, G17)**: none after the final HMAC block in any of the 19 files; the 3 MiB attachment file has
  4 data blocks + the final empty one.
- **KeePassLib defaults** (`generate.exe defaults`; `kdbx40-library-defaults`): a `PwDatabase` made by `New` and
  saved untouched is AES-256, **AES-KDF 600 000 rounds**, GZip. Argon2d and Argon2id `GetDefaultParameters`: V = 0x13,
  I = 2, M = 64 MiB, P = 2. Ciphers shipped: AES-256 (`31C1F2E6…`) and ChaCha20 (`D6038A2B…`) only, no Twofish. The
  KeePass application's new-database dialog may choose other values: the GUI was not driven.
- **Argon2 boundaries (#57, G16)**, `generate.exe probe` (save, then re-open with KeePass):
  M = 8 KiB with P = 1, 2 or 4: saved and re-opened; M = 15 KiB and 16 KiB with P = 2: saved and re-opened;
  M = 4 KiB: refused on save (`ArgumentOutOfRangeException`, `p.Memory`); V = 0x10 and V = 0x11: saved and re-opened.
  `generate.exe argon2` against the `argon2` CLI (Ubuntu `argon2` 0~20190702): identical tags for valid inputs
  (V 0x13 and 0x10, M ≥ 8·P KiB); for M = 8 KiB with P = 2 (and 4) KeePass returns a tag where the CLI refuses
  ("Memory cost is too small"), and that tag differs from M = 16 KiB, P = 2; for V = 0x11 KeePass returns a tag
  different from both 0x10 and 0x13 (the CLI refuses "invalid Argon2 version"). How KeePass computes m < 8p is not
  documented and was not looked up (clean room); black-box trial: for M = 8 KiB with P = 2 and 4 and M = 15 KiB
  with P = 2, KeePass's tag equals Argon2 with the stated m in H_0 and a matrix of 8p blocks (a throwaway, modified copy of
  KDBXKit's Argon2, lane check removed and block count forced to 8p; the probe is **not in the repository**). The
  KeePass tags of these 3 inputs and of a valid control (16 KiB, P = 2), from `generate.exe argon2`, are recorded as
  the 4 "argon2" records of `../vectors/keepass-2.62.json` (password, salt, parameters, tag) so LOT-005b can
  reproduce the claim. Owner decision (#57, lesson K9): accept m < 8p as KeePass computes it, refuse V = 0x11; implemented in LOT-005b (#79), where these 4 tags pass.
- **XML key file (G3)**: `KcpKeyFile.Create` writes the XML v2.0 format (`Meta/Version` 2.0, `Data Hash="…"`, 64 hex
  digits in 8 groups on two lines).
- **XML written** (from the plain export; the encrypted files are the same writer): `Meta/Generator` is empty when
  KeePassLib is used outside the KeePass application; entry tags `web`, `sample` come back sorted, `sample;web`;
  times are ISO text in the export (KDBX 4 files store Base64 seconds, G9).
- **TOTP (`TimeOtp-*`)**: KeePassLib's non-GUI API offers no writer for these fields (only `HmacOtp.Generate`; the
  OTP generator settings are a GUI form, `KeePass.Forms.OtpGeneratorForm`, not driven). The four `TimeOtp-*` fields
  here are set as plain strings with the names keepass.info/help/base/placeholders.html#otp documents; KeePass keeps
  them as given (`TimeOtp-Secret-Base32` protected, the others not).

## Files

| File | Version | Cipher | KDF (cost) | Compression | Key | Extra | SHA-256 |
|---|---|---|---|---|---|---|---|
| `kdbx40-aeskdf-aes.kdbx` | 4.0 | aes256 | aeskdf (1000 rounds) | GZip | password | no 4.x feature (G8); inner stream 3 (decrypted) | `887a0578a77618e7…` |
| `kdbx40-aeskdf-chacha20.kdbx` | 4.0 | chacha20 | aeskdf (1000 rounds) | GZip | password | inner stream 3 (decrypted) | `ec39fa2d9f05ef8c…` |
| `kdbx40-argon2d-aes.kdbx` | 4.0 | aes256 | argon2d v0x13 (2 it, 1024 KiB, p=2) | GZip | password |  | `cc5255e538083e96…` |
| `kdbx40-argon2d-aes-16kib-p2.kdbx` | 4.0 | aes256 | argon2d v0x13 (2 it, 16 KiB, p=2) | GZip | password | RFC 9106 lane minimum m = 8p | `04f95a5ad542f599…` |
| `kdbx40-argon2d-aes-8kib-p1.kdbx` | 4.0 | aes256 | argon2d v0x13 (2 it, 8 KiB, p=1) | GZip | password | KDBX minimum M | `644294aa5d3e900d…` |
| `kdbx40-argon2d-aes-8kib-p2.kdbx` | 4.0 | aes256 | argon2d v0x13 (2 it, 8 KiB, p=2) | GZip | password | m < 8p: KeePass opens it, KDBXKit too since LOT-005b (G16, #57) | `70383ae95bc758ac…` |
| `kdbx40-argon2d-aes-attachment.kdbx` | 4.0 | aes256 | argon2d v0x13 (2 it, 1024 KiB, p=2) | GZip | password | 3 MiB attachment `large.bin`, 4 data blocks | `25a2b4c3986d3ffd…` |
| `kdbx40-argon2d-aes-keyfile.kdbx` | 4.0 | aes256 | argon2d v0x13 (2 it, 1024 KiB, p=2) | GZip | password + `kdbx40-argon2d-aes-keyfile.keyx` (XML v2.0 by KeePass, SHA-256 `8be79882df859dd3…`) |  | `7a58ecdf78d6a003…` |
| `kdbx40-argon2d-aes-v10.kdbx` | 4.0 | aes256 | argon2d **v0x10** (2 it, 1024 KiB, p=2) | GZip | password | Argon2 version 0x10 | `7810a582cfd1b01d…` |
| `kdbx40-argon2d-chacha20.kdbx` | 4.0 | chacha20 | argon2d v0x13 (2 it, 1024 KiB, p=2) | GZip | password |  | `d7047de19c89ce50…` |
| `kdbx40-argon2id-aes.kdbx` | 4.0 | aes256 | argon2id v0x13 (2 it, 1024 KiB, p=2) | GZip | password |  | `63b445653fa52a1f…` |
| `kdbx40-argon2id-chacha20.kdbx` | 4.0 | chacha20 | argon2id v0x13 (2 it, 1024 KiB, p=2) | GZip | password |  | `93a65e1f50560909…` |
| `kdbx40-library-defaults.kdbx` | 4.0 | aes256 | aeskdf (600000 rounds) | GZip | password | KeePassLib defaults; inner stream 3 (decrypted) | `a85072210aca7a52…` |
| `kdbx41-aeskdf-aes.kdbx` | 4.1 | aes256 | aeskdf (1000 rounds) | GZip | password | 4.1 features; inner stream 3 (decrypted) | `6bc3f8d72791123e…` |
| `kdbx41-aeskdf-chacha20.kdbx` | 4.1 | chacha20 | aeskdf (1000 rounds) | GZip | password | 4.1 features; inner stream 3 (decrypted) | `bb45c42cfcb66629…` |
| `kdbx41-argon2d-aes.kdbx` | 4.1 | aes256 | argon2d v0x13 (2 it, 1024 KiB, p=2) | GZip | password | 4.1 features | `575a3bea95514076…` |
| `kdbx41-argon2d-chacha20.kdbx` | 4.1 | chacha20 | argon2d v0x13 (2 it, 1024 KiB, p=2) | GZip | password | 4.1 features | `09547a8a02299f66…` |
| `kdbx41-argon2id-aes.kdbx` | 4.1 | aes256 | argon2id v0x13 (2 it, 1024 KiB, p=2) | GZip | password | 4.1 features | `fd6c27dba39e2058…` |
| `kdbx41-argon2id-chacha20.kdbx` | 4.1 | chacha20 | argon2id v0x13 (2 it, 1024 KiB, p=2) | GZip | password | 4.1 features | `c648e15b720f2790…` |

Full digests and every expected value: `../vectors/keepass-2.62.json` (19 "file" records, 19 content records, 4 "argon2" records).
Tests: `ReferenceFixtureTests` (shared with the KeePassXC set).

## Not covered
- KDBX 3.1 written by KeePass: 2.62 does not write it (above). Twofish: not shipped by KeePass 2.62 (plugin only).
- The KeePass application's own choices for a new database (GUI dialog), and the TOTP fields its OTP dialog writes.

## Regenerate
Unpack the official zip after checking its SHA-256 against keepass.info/integrity.html, then
`KEEPASS_DIR=<unpacked folder> ./generate.sh <empty work folder outside the repo>` (Mono with `mcs`, Python 3 with
`cryptography`), then update the table above. Every file changes (random seeds, salts, IVs, UUIDs, times): commit them
with the new vectors file.
