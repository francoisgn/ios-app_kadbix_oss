# Kadbix clean-room research: KDBX / KeePass specifications

Research date: 2026-12-01. "Fetched" = page retrieved in this session and read. "Unverified" = not confirmed from a primary source.

## 1. Official spec references

### 1.1 keepass.info pages (all fetched, HTTP 200)

| Page | URL | What it gives | Kadbix need |
|---|---|---|---|
| KDBX File Format Specification (defines **4.1**, the latest; this is the normative spec) | https://keepass.info/help/kb/kdbx.html | Header, variant dictionary, key computation, HMAC block stream, inner header, inner encryption, pointer to XSD | All of it |
| KDBX 4 summary (changes vs 3.1) | https://keepass.info/help/kb/kdbx_4.html | Rationale and delta from 3.1; also the only place that describes 3.1 differences | Read support for 3.1 if wanted |
| KDBX 4.1 summary | https://keepass.info/help/kb/kdbx_4.1.html | Delta 4.0 to 4.1 | Yes |
| XML schema (KDBX 4.1, annotated) | https://keepass.info/help/download/KDBX_XML.xsd (fetched, 23 KB; link is `../download/KDBX_XML.xsd` from the kdbx.html page) | Normative XML structure | Yes |
| Master key / key files | https://keepass.info/help/base/keys.html | Key file kinds (XML, 32 bytes, 64 hex, hashed) | Yes |
| Security (KDF/cipher overview) | https://keepass.info/help/base/security.html | SHA-256 compression of key components, AES-KDF, Argon2d/id, ChaCha20 | Background |
| Field references | https://keepass.info/help/base/fieldrefs.html | `{REF:<Wanted>@<SearchIn>:<Text>}` | Optional |
| Placeholders | https://keepass.info/help/base/placeholders.html | `{TITLE}`, `{S:Name}`, `{TIMEOTP}`, `{HMACOTP}`, TimeOtp fields | TOTP: yes. Rest optional |
| Legal / terms / privacy | https://keepass.info/help/base/terms.html | Ads statement, trademark paragraph | Section 4 |
| KeePass 2.x license | https://keepass.info/help/v2/license.html | KeePass program is GPL v2 or later | See clean-room note |
| 2.47 and 2.48 release notes | https://keepass.info/news/n210109_2.47.html, https://keepass.info/news/n210507_2.48.html | When {TIMEOTP}, XML key file v2, KDBX 4.1 arrived | Background |

Not found: no separate KDBX 3.1 spec page. `https://keepass.info/help/kb/kdbx_3.1.html` and `kdbx_3.html` both return 404. The spec at kdbx.html states "This specification defines the latest version (4.1)" and says only that header IDs 1, 5, 6, 8, 9 and 10 "were used in previous versions". The 3.1 layout is therefore not specified by any primary document I could find; the only 3.1 information is the delta list on kdbx_4.html. A 3.1 reader would need information beyond the official pages (unverified; 3.1 read support is probably best left out or flagged as a separate decision).

### 1.2 Key facts from the 4.1 spec (https://keepass.info/help/kb/kdbx.html)

- Little-endian integers, bool = 1 byte, UTF-8 strings without BOM or terminator, UUID = 16 bytes (Base64 in XML).
- File start: signature 1 `0x9AA2D903`, signature 2 `0xB54BFB67`, version UInt32 (high word major, low word minor; 4.1 = `0x00040001`). Loader may open a file with higher minor, ignoring unknown items, with a warning recommended.
- Layout: header, SHA-256 of header (corruption check), HMAC-SHA-256 of header, then HMAC-protected block stream containing (encrypted, optionally GZip-compressed) inner header + XML.
- Outer header field = `t (1 byte) ‖ s (Int32) ‖ V`. IDs: 0 end (value `0D 0A 0D 0A`, exactly once, last), 2 cipher UUID, 3 compression (UInt32: 0 none, 1 GZip), 4 master seed (32 bytes), 7 IV/nonce (16 for AES, 12 for ChaCha20), 11 KDF parameters (variant dictionary), 12 public custom data (variant dictionary). IDs 1, 5, 6, 8, 9, 10 are legacy.
- Cipher UUIDs: AES-256 CBC PKCS#7 `31C1F2E6BF714350BE5805216AFC5AFF` (FIPS 197); ChaCha20 `D6038A2B8B6F4CB5A524339A31DBB59A` (RFC 8439).
- KDF UUIDs (key `$UUID`): AES-KDF `C9D9F39A628A4460BF740D08C18A4FEA`, Argon2d `EF636DDF8C29444B91F7A9A403E30A0C`, Argon2id `9E298B1956DB4773B23DFC3EC6F0A1E6`.
- AES-KDF params: `S` Byte[32] seed, `R` UInt64 rounds. Argon2 params: `V` UInt32 version (0x10 or 0x13, 0x13 recommended), `S` Byte[] salt (min 8, max 0x3FFFFFFF, recommended 32), `I` UInt64 iterations (1..0xFFFFFFFF), `M` UInt64 memory **in bytes** (min 8192, max 0x7FFFFFFF), `P` UInt32 parallelism (1..0x00FFFFFF). (The kdbx_4.html page also mentions no secret key and no associated data for Argon2, 32-byte tag; source: https://keepass.info/help/kb/kdbx_4.html.)
- Variant dictionary: UInt16 version (0x0100; high byte critical, refuse if unsupported), items `type(1) ‖ keyLen(Int32) ‖ key ‖ valLen(Int32) ‖ val`, terminated by a 0x00 byte. Types: 0x04 UInt32, 0x05 UInt64, 0x08 Bool, 0x0C Int32, 0x0D Int64, 0x18 String, 0x42 Byte[]. Item order is arbitrary.
- Key computation: R = SHA-256 of concatenation of (in order, each optional) SHA-256(UTF-8 password), key-file key, key-provider key, Windows-account (DPAPI) key. T = KDF(R). Cipher key = SHA-256(S ‖ T). HMAC key base = SHA-512(S ‖ T ‖ 0x01). Header HMAC key = SHA-512(0xFFFFFFFFFFFFFFFF ‖ that base). Block i HMAC key = SHA-512(i ‖ base) with i as UInt64.
- HMAC block stream: block = `HMAC-SHA-256(i ‖ s ‖ M) ‖ s ‖ M`, i UInt64 LE index (implicit, not stored), s Int32 size. KeePass writes 1 MiB blocks; stream ends with an empty block (s = 0).
- Inner header: `t ‖ s ‖ V` fields: 0 end (empty value), 1 inner cipher (Int32: 2 Salsa20, 3 ChaCha20 default), 2 inner key (byte array), 3 binary (`flags byte ‖ content`, flag 0x01 = protect in memory). Binaries referenced from XML by zero-based index.
- Inner encryption: one stream cipher instance, state never reset, protected values encrypted in document order. Salsa20: key = SHA-256(K), nonce = `E8 30 09 4B 97 20 5D 2A`. ChaCha20: K should be 64 bytes, H = SHA-512(K), key = H[0..31], nonce = H[32..43].
- Note the minor discrepancy: kdbx_4.html says the HMAC key per block is "SHA-512(i ‖ K)" in compact notation; kdbx.html gives the full derivation above. Use kdbx.html.

### 1.3 Key file formats (https://keepass.info/help/base/keys.html)

Four forms: XML (default in KeePass 2.x), exactly 32 bytes (used directly), exactly 64 hex chars on one line (decoded to 32 bytes), any other file (hashed, "typically 256-bit with SHA-256"). XML key files "version 2.0 or higher" carry a hash to verify key integrity. The 2.47 release notes say: "Enhanced XML key file format (added hash that allows to verify the integrity of the key; values are now encoded using hexadecimal characters ...)" (https://keepass.info/news/n210109_2.47.html).

**Gap (important):** I found no official prose specification of the XML key file element layout (v1.00 base64 vs v2.0 hex, the `Hash` attribute algorithm and length, how hex is grouped). The keepass.info pages above do not give it. The only primary source is KeePass's own source file `KeePassLib/Keys/KcpKeyFile.Xml.cs` (browsable at https://sources.debian.org/src/keepass2/2.57%2Bdfsg-3/KeePassLib/Keys/KcpKeyFile.Xml.cs), which is GPL v2+ code and **not read** by me, because of the clean-room rule. Search engines show example v2.0 files (Meta/Version 2.0, Key/Data with a Hash attribute) but only as third-party mirrors. Marked **unverified**: hash algorithm and truncation, exact whitespace and grouping of hex, handling of v1.00 base64. Decision needed: ask Dominik Reichl in the KeePass forum for a prose spec, or have one person who has not seen Kadbix code extract a prose description from the KeePass source for another to implement (a two-team process), or limit Kadbix to the 32-byte, 64-hex and hashed forms plus XML read-only after clearance.

### 1.4 XML schema notes

The XSD (https://keepass.info/help/download/KDBX_XML.xsd) is annotated and titled "KDBX 4.1 XML Schema", Copyright 2007-2026 Dominik Reichl. It declares `Meta` (Generator, HeaderHash (pre-4 only), SettingsChanged, Database name/description, DefaultUserName, MaintenanceHistoryDays, Color, CustomIcons, CustomData, ...) and `Root` (Groups, Entries, DeletedObjects). It requires unique UUIDs (`KUuid`, history entries are the exception) and enforces CustomIcon references. Contains the 4.1 items `Tags` (4 occurrences), `QualityCheck`, `PreviousParentGroup` (3), `LastModificationTime` (3). The XSD license is not stated on the page (unverified; treat as documentation of the file format).

KeePass XML (the export format "KeePass XML (2.x)") is a separate, plain-XML export; no separate spec page was found. KDBX-internal XML is as in the XSD (unverified whether the plain export differs in protected-value handling).

### 1.5 Field references and placeholders (mobile-relevant subset)

- Field reference: `{REF:<WantedField>@<SearchIn>:<Text>}`; codes T title, U username, P password, A URL, N notes, I UUID, O other custom strings (SearchIn only). First match wins; use UUID (`{REF:P@I:<32 hex>}`) to be unambiguous. Wanted field cannot be a custom string. No recursion limit documented. (https://keepass.info/help/base/fieldrefs.html)
- Placeholders: `{TITLE}`, `{USERNAME}`, `{PASSWORD}`, `{URL}`, `{S:Name}`, `{T-CONV:/Text/Type/}`. (https://keepass.info/help/base/placeholders.html) The page documents desktop KeePass; mobile support is Kadbix's decision. Auto-Type is desktop-only; an iOS client probably needs only the entry field values plus `{REF:}` and `{S:}` resolution if it wants parity (decision).
- TOTP (KeePass 2.47+; `{TIMEOTP}` added in 2.47 per https://keepass.info/news/n210109_2.47.html): exactly one secret field among `TimeOtp-Secret` (UTF-8), `TimeOtp-Secret-Hex`, `TimeOtp-Secret-Base32`, `TimeOtp-Secret-Base64`; optional `TimeOtp-Length` (default 6, max 8), `TimeOtp-Period` (default 30), `TimeOtp-Algorithm` (`HMAC-SHA-1` default, `HMAC-SHA-256`, `HMAC-SHA-512`). HOTP: `HmacOtp-Secret`, `-Hex`, `-Base32`, `-Base64`, and `HmacOtp-Counter` (default 0, auto-incremented). The 2.48 notes say Base32 padding is added automatically if needed (https://keepass.info/news/n210507_2.48.html, via search result; the specific line was not re-read in full: partly unverified).
- De-facto interop: KeePassXC stores TOTP in an `otp` attribute as an `otpauth://` URI, and has a legacy form `TOTP Seed` / `TOTP Settings` ("period;digits"); it also reads KeePass 2 `TimeOtp-*`. Sources are KeePassXC commit/test code and third-party docs (e.g. https://git.tjdev.de/mirror/keepassxc/commit/c8fc25ea5cef255816c1316e0e4810cc64d50e6e, https://support.keepassium.com/docs/one-time-passwords/). **No official KeePassXC doc found for these attribute names** (the user guide https://keepassxc.org/docs/KeePassXC_UserGuide.html describes TOTP setup in the UI, `{TOTP}` placeholder, and the Steam case is not documented there). Unverified: exact precedence rules. Recommendation: read all three, write the form the file already uses, and write `otp` (otpauth URI, RFC-style key URI format; the otpauth URI format spec is the Google Authenticator "Key Uri Format" wiki, not fetched: unverified) for new entries only after deciding.

### 1.6 Passkeys (de-facto convention, KeePassXC)

- Official KeePassXC user guide (https://keepassxc.org/docs/KeePassXC_UserGuide.html, fetched): passkeys work through the Browser Integration extension; a registered passkey creates an entry under group "KeePassXC-Browser Passwords" with "(passkey)" appended to the title; the entry "holds additional attributes that are used for authenticating the passkey"; multiple passkeys per site are possible; passkeys can be exported/imported as JSON `.passkey` files (unencrypted). **The guide does not name the attributes.**
- Attribute names and meaning appear only in KeePassXC source and PRs, and a third-party doc: `KPEX_PASSKEY_CREDENTIAL_ID` (base64url), `KPEX_PASSKEY_PRIVATE_KEY_PEM` (PKCS#8 PEM), `KPEX_PASSKEY_RELYING_PARTY` (domain), `KPEX_PASSKEY_USERNAME`, `KPEX_PASSKEY_USER_HANDLE` (base64url). Sources: https://keepasspasskey.github.io/docs/user-guide/ (third-party), KeePassXC PR https://www.github.com/keepassxreboot/keepassxc/pull/10408 and issue https://github.com/keepassxreboot/keepassxc/issues/10775 (surfaced by search, not opened in full: unverified). A third-party doc also mentions two backup flag attributes (`KPEX_PASSKEY_FLAG_BE` / `_BS`) - unverified.
- Also relevant: the FIDO Alliance Credential Exchange Format (https://fidoalliance.org/specs/cx/cxf-v1.0-ps-errata-20260309.pdf, appeared in search; not fetched: unverified) is the emerging standard for passkey portability.
- Clean-room caution: KeePassXC code is GPL; use only the above documentation-level facts, and treat any additional attribute detail as needing confirmation from KeePassXC maintainers or a documented source.

### 1.8 KDBX 3.1, as far as the official pages describe it (re-read 2026-12-01)

From https://keepass.info/help/kb/kdbx_4.html (a delta page; 3.1 has no specification of its own):
- "Up to KDBX 3.1, header field lengths were 2 bytes wide."
- AES-KDF seed in header field ID 5 (`TransformSeed`), rounds in ID 6 (`TransformRounds`); "KDBX 3.1 only supports AES-KDF".
- Encryption IV (ID 7, `EncryptionIV`) "was always 16 bytes (128 bits) long".
- Header authenticated by "a SHA-256 hash stored in the encrypted part of the database file" (XML `Meta/HeaderHash`).
- Data blocks: "a data block was authenticated by verifying a SHA-256 hash of the block after decrypting it"
  (`HashedBlockStream`, MAC-then-Encrypt); no byte layout given.
- Inner random stream ID and key in the outer header (ID 10 stream ID, 8 key; 9 is the stream start bytes: derived/KEEFORGE-132966f.md §G1.2); Salsa20 was the default.
- Attachments "encoded using Base64 and stored in the XML part".
Not given anywhere: the hashed block layout, the stream start bytes, the AES-KDF algorithm, the 3.1 timestamp
encoding. These stay gaps G1/G2 of [KDBX-NOTES.md](KDBX-NOTES.md), closed by black-box observation.

kdbx.html lists only AES-256 and ChaCha20 as built-in ciphers ("Plugins can provide more encryption algorithms");
Twofish is a plugin cipher in KeePass (fr.wikipedia.org/wiki/KeePass, KeePassXC supports it natively): read support
only, after the built-in ones. Its cipher UUID is in no specification: KDBX-NOTES G14 (black-box, #60). Current KeePass 2.x release: 2.62 (4 November 2026, per fr.wikipedia.org/wiki/KeePass),
the version to use as the black-box oracle.

### 1.7 External primary standards (all URLs fetched, HTTP 200)

| Standard | URL | Version | Kadbix need |
|---|---|---|---|
| RFC 9106 Argon2 | https://www.rfc-editor.org/rfc/rfc9106 | Sept 2021 | Argon2d (0x13) and Argon2id; v1.0 (0x10) also permitted by KDBX. Must implement or link an implementation (CryptoKit has none; implementation required) |
| Argon2 specification v1.3 (PHC release) | https://raw.githubusercontent.com/P-H-C/phc-winner-argon2/master/argon2-specs.pdf (the PDF only; the repository's code is not read) | 2017-03-24 | Appendix C.1: v1.3 XORs new blocks into the old ones on later passes where v1.0 (0x10) overwrote them; the only source for KDBX version 0x10 (KDBX-NOTES G16, LOT-005) |
| RFC 7693 BLAKE2 | https://www.rfc-editor.org/rfc/rfc7693 | Nov 2015 | BLAKE2b, the hash H of Argon2 (RFC 9106 §3.2); Appendix A and E vectors (LOT-005) |
| RFC 8439 ChaCha20-Poly1305 | https://www.rfc-editor.org/rfc/rfc8439 | June 2018 | Only the ChaCha20 stream part (96-bit nonce, 32-bit counter). KDBX uses no Poly1305. Check counter start (RFC: block counter 0 unless stated; KDBX spec does not say: unverified) |
| FIPS 197 AES | https://nvlpubs.nist.gov/nistpubs/FIPS/NIST.FIPS.197-upd1.pdf | Update 1, 2023 | AES-256, CBC with PKCS#7 (padding comes from the KDBX spec; CBC from NIST SP 800-38A, not fetched), AES-KDF uses AES-256 ECB on a 32-byte block (the KDBX page does not describe the AES-KDF algorithm: unverified, see Section 5) |
| Twofish paper | https://www.schneier.com/wp-content/uploads/2016/02/paper-twofish-paper.pdf (SHA-256 de899d0c…62a3); test values: https://www.schneier.com/wp-content/uploads/2015/12/twofish-kat.zip (data files only; SHA-256 b2d05566…75e5) | B. Schneier et al., 15 June 1998; KAT diskette 1998-06-09 | Twofish-256 block cipher (§4), read-only outer cipher (G14, LOT-019). Monte Carlo procedure: NIST "Description of Known Answer Tests and Monte Carlo Tests for AES Candidate Algorithm Submissions" §4.3–4.4 (katmct.pdf, mirror wiretapped.mirrorservice.org; csrc.nist.gov returns 404) |
| RFC 2104 HMAC | https://www.rfc-editor.org/rfc/rfc2104 | Feb 1997 | HMAC-SHA-256 for header and blocks |
| RFC 6238 TOTP | https://www.rfc-editor.org/rfc/rfc6238 | May 2011 | TOTP with SHA-1/256/512 |
| RFC 4226 HOTP | https://www.rfc-editor.org/rfc/rfc4226 | Dec 2005 | Dynamic truncation, HOTP |
| Salsa20 spec | https://cr.yp.to/snuffle/spec.pdf (also https://cr.yp.to/snuffle/salsafamily-20071225.pdf) | D.J. Bernstein, 2005/2007 | Inner stream cipher id 2 only (legacy KDBX 3.x files). Salsa20/20, 8-byte nonce, 64-bit counter |
| SHA-256 / SHA-512 | FIPS 180-4 (not fetched: unverified URL) | - | Key derivation; available in CryptoKit |
| GZip | RFC 1952 (not fetched), DEFLATE RFC 1951 | - | Compression id 1 |

## 2. Test vectors and sample databases

- keepass.info: **no official test vectors or sample KDBX files found** on the spec pages or download page (unverified for the SourceForge file tree; https://sourceforge.net/projects/keepass/files/ was not browsed).
- Algorithm-level vectors are in the standards themselves: RFC 9106 Section 5 (Argon2 test vectors), RFC 8439 (ChaCha20 vectors), RFC 2104 and RFC 4231 (HMAC-SHA-2, not fetched), RFC 4226 Appendix D, RFC 6238 Appendix B (TOTP), FIPS 197 Appendix examples, Salsa20 spec. These are the safest clean-room vectors.
- KeePassXC test data (`tests/data/*.kdbx`, `*.keyx` etc., e.g. `FileKeyXmlV2.keyx`, `FileKeyXmlV2HashFail.keyx`) exists in https://github.com/keepassxreboot/keepassxc (mirror paths seen in search results). The directory listing could not be fetched (GitHub 403 in this session). License: KeePassXC `COPYING` is GPL (header read: "KeePassXC ... This program is free software ..."); the license of the test data files specifically is **unverified**. Using them as black-box test inputs is arguably fine, but copying them into an MPL-2.0 repo needs a license decision. Safer: generate Kadbix's own fixtures and round-trip with KeePass/KeePassXC as external tools.
- KeePass's own license is GPL v2+ (https://keepass.info/help/v2/license.html).

## 3. Changes per version

| Item | KDBX 3.1 | KDBX 4.0 | KDBX 4.1 |
|---|---|---|---|
| Format version word | 0x0003_0001 (3.1; unverified in primary docs) | 0x0004_0000 | 0x0004_0001 |
| Outer header field length | 2 bytes | 4 bytes (Int32) | 4 bytes |
| KDF | AES-KDF only; header IDs 5 (TransformSeed) and 6 (TransformRounds) | ID 11 variant dictionary; AES-KDF or Argon2d (Argon2id added in 2.4x: kdbx.html lists it; version in which it appeared unverified) | same |
| Cipher | AES-256 | AES-256 or ChaCha20 (IV 12 bytes) | same |
| Header authentication | SHA-256 stored in XML `HeaderHash` (obsolete) | SHA-256 plain + HMAC-SHA-256 | same |
| Data authentication | SHA-256 of plaintext blocks (MAC-then-encrypt, "hashed block stream") | HMAC-SHA-256 over ciphertext blocks | same |
| Inner random stream ID and key | Outer header (IDs 10 and 8 respectively; derived/KEEFORGE-132966f.md §G1.2) | Inner header (IDs 1 and 2) | same |
| Default inner stream | Salsa20 | ChaCha20 (Salsa20 still allowed) | same |
| Attachments | Base64 in XML `Binaries` | Inner header binaries (ID 3), referenced by index | same |
| Timestamps in XML | ISO text | Base64 of Int64 seconds since 0001-01-01 UTC (kdbx_4.html changelog) | same |
| Plugin data | no | Header ID 12 public custom data; `CustomData` on entries and groups; `Meta/SettingsChanged` | same |
| Group `Tags` | no | no | yes |
| Entry `QualityCheck` | no | no | yes (default on) |
| `PreviousParentGroup` (entry, group) | no | no | yes |
| Custom icon `Name`, `LastModificationTime`; deleted icons logged in DeletedObjects | no | no | yes |
| `Meta/CustomData/Item/LastModificationTime` | no | no | yes |
| Header changes | - | - | **None** (kdbx_4.1.html mentions no header change; only the version word) |
| When KeePass writes it | - | 2.35+: only if non-AES KDF, plugin data, or custom data; 2.44+: also when ChaCha20 | 2.48+: only if a 4.1 feature is used (tagged group, disabled quality check, named or timestamped custom icon, timestamped custom data item); PreviousParentGroup alone does not trigger 4.1 |

Sources: https://keepass.info/help/kb/kdbx_4.html, https://keepass.info/help/kb/kdbx_4.1.html, https://keepass.info/help/kb/kdbx.html. Facts for 3.1 not on these pages (version word, exact 3.1 header IDs 8/9, hashed block stream layout, stream start bytes) are from the "IDs 1,5,6,8,9,10 are legacy" remark only; the rest is **unverified** against a primary source.

## 4. keepass.info ports listing, ads, naming

All from https://keepass.info/download.html unless noted (fetched and parsed from raw HTML).

- **Listing**: section "Contributed/Unofficial KeePass Ports" (apps by other developers). iOS apps have no separate heading; they sit in the ports list with a platform label, e.g. "Strongbox (for iPhone / iPad / MacOS)", "KeePassium (for iPhone / iPad / MacOS)", "KeeForge", "OneKeePass (for Android / iPhone / iPad)", also SyncPass, Passwordix, MiniKeePass (some of these appear commented out/partly visible; current visible set not fully verified). Each entry: icon, link (store or project page), platform note. Compatibility legend: no badge = KeePass 2.x and 1.x, "2.x only", "1.x only".
- **How to submit**: the download page contains **no submission instructions**. No other keepass.info page I read states a process (links.html, contact.html, terms, donate). How requests are handled is **unverified**: the contact page says support questions and suggestions go to the forums, and e-mail/post/phone are only for "legal issues (like requests for KeePass distribution permission in magazines), security vulnerabilities or donation questions"; other mail "will be ignored" (https://keepass.info/contact.html). Likely route: a forum thread or feature request on the SourceForge forums (https://sourceforge.net/p/keepass/discussion/, reachable, not examined for an existing ports-listing thread).
- **Ads**: yes, the site is ad-financed. Terms page: "our website is financed by advertising" and refers to a privacy-settings link at the bottom of "a page that displays ads (there are no ads on the 'Legal Documentation' page)" (https://keepass.info/help/base/terms.html). I found no advertising rate card or advertiser contact page.
- **Sponsorship**: the Donate page (https://keepass.info/donate.html) offers PayPal and bank transfer and shows a "List of Contributors" table of company donors with text and links. It says: "If you want to be listed in the table above, please contact the KeePass team for details before making a donation." Hence donors can buy a listed mention; this is separate from the ports list and nothing says donation influences port listing (unverified either way).
- **Dominik Reichl and requests**: contact page sends users to forums; e-mail is for legal, security, donation matters only; forum support is by volunteers (https://keepass.info/help/base/credits.html: SourceForge hosts forums and trackers). No statement on turnaround. Unverified beyond that.
- **Naming policy** (verbatim from download.html): "'KeePass' is the password manager developed by Dominik Reichl. Any software by other developers that is using the name 'KeePass' in the software's name without any direct non-numeric/non-special prefix/suffix is abusing the name 'KeePass' and we do not recommend such software. For example, 'KeePassDroid' is ok, but 'KeePass Droid' is not." So a name containing KeePass glued to another word (KeePassDroid style) is accepted by that page; using the bare or space-separated name is "abuse" and unrecommended. "Kadbix" avoids the issue entirely. The terms page has a generic trademark paragraph only ("All brands and trademarks mentioned ... are subject to the provisions of the applicable trademark law") and no naming policy (https://keepass.info/help/base/terms.html). Whether "KeePass" is a registered trademark: unverified (not stated on keepass.info). Practical advice: do not put "KeePass" in the app name or icon; describe as "compatible with KDBX / KeePass databases" in text only (nominative use; legal review is the team's call).

## 5. Ambiguities and decisions for the implementer

1. **AES-KDF algorithm is not described** in the 4.1 spec (only parameters S and R). The standard KeePass method (AES-256-ECB applied R times to each 16-byte half of the 32-byte key, then SHA-256) comes from KeePass source/other docs; the keepass.info pages only say "based on iterating AES" (https://keepass.info/help/base/security.html). Treat as **unverified from a primary spec**; needs a prose source or a clean-room-safe derivation process.
2. **XML key file v2.0 prose spec missing** (see 1.3), including the `Hash` rule.
3. **Argon2 details**: spec lists V, S, I, M (bytes), P; the 32-byte tag, no secret, no associated data come from kdbx_4.html. M is in bytes while RFC 9106 uses KiB: convert (M/1024). Argon2id UUID is in the spec but the kdbx_4.html page only mentions Argon2d.
4. **Unknown XML elements**: the spec says an app "may try to load" a higher-minor file "ignoring any unknown items", with a warning recommended, so data loss on save is possible. Decision: preserve unknown elements (and unknown `CustomData`, unknown header and variant dictionary items) on round trip, or warn. Header ID 12 (public custom data) must be preserved verbatim; plugin data otherwise lost.
5. **Header field order and unknown IDs**: spec says only the end-of-header field (0) is last and exactly once; no order for others; unknown IDs behaviour is not stated for the outer header. Choose: skip unknown IDs and preserve them.
6. **Variant dictionary** item order is arbitrary; unsupported value type: "a confirmation/warning should be displayed or loading should fail". Choose strict (fail) or warn.
7. **Binary pool dedup**: spec lists "attachment deduplication" as a feature and says binaries are referenced by inner-header index; it does not say how to decide duplicates (hash of content and flag?) or what to do with flag differences. Also unreferenced binaries: keep or drop is unstated. The XSD has the Binary reference (`Ref` attribute) semantic; confirm in XSD.
8. **Inner stream order**: the protected-value stream order is document order, including history entries and custom strings with `Protected="True"`; the spec states ordering matters but does not enumerate which elements are protected (default: Password; others per the `ProtectXxx` Meta flags and per-value `Protected` attribute: check the XSD, unverified in detail).
9. **Compression off + KDBX 4**: allowed (id 0); the inner header and XML are in the same stream either way.
10. **ChaCha20 outer cipher counter** and nonce use: spec says "ChaCha20 (RFC 8439)", 12-byte nonce; initial block counter is not stated (RFC 8439 allows any; RFC examples use 0 and 1). Unverified; KeePass-produced test files would settle it.
11. **Timestamps**: KDBX 4 uses Base64 Int64 seconds since 0001-01-01; the XSD declares `TDateTime`; whether 4.x readers must also accept ISO text (KeePass does for compatibility) is unstated in primary docs (unverified).
12. **Format version rules**: accept major 4 (and 3 if supported); minor higher than known: warn and preserve. Write 4.0 unless a 4.1 feature is used (KeePass behaviour) or always 4.1 (simpler, but readers older than KeePass 2.48 may reject). The 4.1 spec is silent on which to write; KeePass's behaviour is documented in kdbx_4.1.html.
13. **UUIDs, IDs**: Base64 in XML; history entries share the parent UUID (XSD comment).
14. **Recycle bin, DeletedObjects, history limits, Meta fields**: behaviour is in the XSD annotations and desktop help, not the KDBX prose spec.
15. **Field references/placeholder semantics** (case, recursion, nesting) are only partly documented (no recursion limit stated).
16. **Passkey and TOTP interop attributes** are de-facto and undocumented officially (1.5, 1.6); decide whether to read-only, round-trip-preserve, or write.
17. **Clean-room risk**: KeePass is GPL v2+ and KeePassXC is GPL; the official XSD and kdbx.html are the spec. Source-code-only facts (AES-KDF details, key file v2 hash) need a documented clean process.
