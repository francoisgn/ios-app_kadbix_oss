# Fixtures written by KeePassXC 2.7.10 (black box, LOT-011)

Generated on 2026-12-03 on macOS 27.2 with KeePassXC 2.7.10 (`keepassxc-cli`, the app installed on the owner's Mac),
ADR 0002 §1: files produced by a reference application, analysed as bytes. **Synthetic data, throwaway
credentials.** Password of every file: `kadbix-fixture-1` (`../vectors/composite-key.json`).

## How they were made (`generate.sh`)
`keepassxc-cli` 2.7.10 cannot choose the cipher, the KDF or the format: `db-create` writes KDBX 3.1 with AES-KDF and
AES-256 (as 2.7.6, `../keepassxc-2.7.6/`), and the GUI could not be driven in an unattended session. So:

1. `seed.py` (pykeepass 4.2.0 in an isolated venv, used only through its public `kp.kdbx` header and `kp.tree` lxml
   tree) takes a `../pykeepass/`
   file (same synthetic content), sets the cipher and the KDF in its header and, for 4.1, adds group tags
   (`Banking`: `finance;sample`), `QualityCheck` False on "Sample login" and a named custom icon
   ("Kadbix fixture icon", a 1×1 PNG) used by `Banking`.
2. **KeePassXC re-writes every file**: `keepassxc-cli db-edit -p` with the same password reads the seed and writes the
   whole file again with its own writer. `generate.sh` fails unless the bytes changed. Markers that KeePassXC wrote
   the result (not only re-encrypted the seed's XML): entry tags `web;sample` come back as `sample,web`, and the 4.1
   variants, saved as KDBX 4.0 by pykeepass, come back as KDBX 4.1 (version bytes `01 00 04 00`). The seeds are not
   kept.
3. Key file: `db-edit --set-key-file` on a missing path makes KeePassXC create an XML key file version 2.0.
4. Attachment: `attachment-import` adds `large.bin` (2 621 440 bytes, SHA-256 counter stream from
   `kadbix-fixture-attachment`, incompressible) to "Sample login"; `attachment-export` reads it back identical.
5. `manifest.py` writes `../vectors/keepassxc-2.7.10.json` from keepassxc-cli's reports (`db-info`: cipher, KDF;
   `export -f xml`: tree, titles, 4.1 features) and from its own walk of the bytes (version, header fields 2 and 3,
   HMAC data blocks and bytes after the final block, SHA-256), never from KDBXKit.

Observed (black box): KeePassXC 2.7.10 keeps the seed's cipher, KDF, KDF cost and compression; it writes **KDBX 4.1**
when the content uses a 4.1 feature and **4.0** otherwise; it rewrites entry tags `web;sample` as `sample,web`;
`attachment-export --stdout` mangles binary content (written as text).

## Files

| File | Version | Cipher | KDF (cost) | Compression | Key | Extra | SHA-256 |
|---|---|---|---|---|---|---|---|
| `kdbx40-aeskdf-aes.kdbx` | 4.0 | aes256 | aeskdf (1000 rounds) | none | password |  | `5fea59b3777d7de3…` |
| `kdbx40-aeskdf-chacha20.kdbx` | 4.0 | chacha20 | aeskdf (1000 rounds) | none | password |  | `b0809dde9ea83a68…` |
| `kdbx40-aeskdf-twofish.kdbx` | 4.0 | twofish | aeskdf (1000 rounds) | none | password |  | `47ebfb168f02c397…` |
| `kdbx40-argon2d-aes-attachment.kdbx` | 4.0 | aes256 | argon2d (2 it, 1024 KiB) | GZip | password | 2.5 MiB attachment | `79d6066bc097210a…` |
| `kdbx40-argon2d-aes.kdbx` | 4.0 | aes256 | argon2d (2 it, 1024 KiB) | GZip | password |  | `059b5542047b8641…` |
| `kdbx40-argon2d-chacha20.kdbx` | 4.0 | chacha20 | argon2d (2 it, 1024 KiB) | GZip | password |  | `63a247a1c3b729a2…` |
| `kdbx40-argon2d-twofish.kdbx` | 4.0 | twofish | argon2d (2 it, 1024 KiB) | GZip | password |  | `d431f92f2ae8eb76…` |
| `kdbx40-argon2id-aes.kdbx` | 4.0 | aes256 | argon2id (2 it, 1024 KiB) | GZip | password |  | `bd8388937e513305…` |
| `kdbx40-argon2id-chacha20-keyfile.kdbx` | 4.0 | chacha20 | argon2id (2 it, 1024 KiB) | GZip | password + `kdbx40-argon2id-chacha20-keyfile.keyx` |  | `17dd29cd010fa81c…` |
| `kdbx40-argon2id-chacha20.kdbx` | 4.0 | chacha20 | argon2id (2 it, 1024 KiB) | GZip | password |  | `1f9cddca4c24b49a…` |
| `kdbx40-argon2id-twofish.kdbx` | 4.0 | twofish | argon2id (2 it, 1024 KiB) | GZip | password |  | `bbfea3a761aff1bb…` |
| `kdbx41-aeskdf-aes.kdbx` | 4.1 | aes256 | aeskdf (1000 rounds) | none | password | 4.1 features | `3a6f7011c43e9815…` |
| `kdbx41-aeskdf-chacha20.kdbx` | 4.1 | chacha20 | aeskdf (1000 rounds) | none | password | 4.1 features | `90173000c39b4ef4…` |
| `kdbx41-aeskdf-twofish.kdbx` | 4.1 | twofish | aeskdf (1000 rounds) | none | password | 4.1 features | `11d9f683225304e2…` |
| `kdbx41-argon2d-aes.kdbx` | 4.1 | aes256 | argon2d (2 it, 1024 KiB) | GZip | password | 4.1 features | `9c9d53726c91f21c…` |
| `kdbx41-argon2d-chacha20.kdbx` | 4.1 | chacha20 | argon2d (2 it, 1024 KiB) | GZip | password | 4.1 features | `bf3909dc2b95cbce…` |
| `kdbx41-argon2d-twofish.kdbx` | 4.1 | twofish | argon2d (2 it, 1024 KiB) | GZip | password | 4.1 features | `d64f0464e8c07dd6…` |
| `kdbx41-argon2id-aes.kdbx` | 4.1 | aes256 | argon2id (2 it, 1024 KiB) | GZip | password | 4.1 features | `e4a3bc56ef0f3cea…` |
| `kdbx41-argon2id-chacha20.kdbx` | 4.1 | chacha20 | argon2id (2 it, 1024 KiB) | GZip | password | 4.1 features | `5657eb0f97b304e6…` |
| `kdbx41-argon2id-twofish.kdbx` | 4.1 | twofish | argon2id (2 it, 1024 KiB) | GZip | password | 4.1 features | `228db87096d715d6…` |

Full digests and every expected value: `../vectors/keepassxc-2.7.10.json`. Cipher UUIDs in the headers: AES-256
`31C1F2E6…`, ChaCha20 `D6038A2B…`, Twofish `AD68F29F576F4BB9A36AD47AF965346C` (gap G14, #60).

## What these files cover
KDBX 4.0 and 4.1 written by KeePassXC for every cipher × KDF pair it offers (Twofish opens once #64 lands; until then
the tests record it as a known issue), an XML v2 key file on KDBX 4, a payload of several HMAC blocks. KeePass 2.62
files (the authoritative writer, lesson K12): `../keepass-2.62/MANIFEST.md`. Tests: `ReferenceFixtureTests`.

## Regenerate
`PYTHON=<venv>/bin/python ./generate.sh <empty work folder outside the repo>` (KeePassXC 2.7.10 required), then
update the table above. Every file changes (random seeds and IVs): commit them with the new vectors file.

## Key file only, no password (made apart from `generate.sh`)
| File | Made by | Key | SHA-256 |
|---|---|---|---|
| `kdbx-keyfile-only.kdbx` | `keepassxc-cli db-create -q --set-key-file kdbx-keyfile-only.keyx -t 100 kdbx-keyfile-only.kdbx` (KeePassXC 2.7.10, 2026-12-07): AES-256, AES-KDF (9 677 419 rounds, chosen by KeePassXC for 100 ms), one empty root group | **no password**, key file `kdbx-keyfile-only.keyx` (XML key file written by KeePassXC) | `1f894681d64b2cb3065759386bf0c8c2eaececa041250ea2702bf44ab216d733` |
| `kdbx-keyfile-only.keyx` | the same command | — | `82f59b12a70a39877d53f139913687116f5fb54af2f01ccf2a811aee1ab64382` |
| `kdbx-keyfile-emptypw.kdbx` | `printf '\ny\n' \| LC_ALL=en_US.UTF-8 keepassxc-cli db-create -p --set-key-file kdbx-keyfile-emptypw.keyx -t 100 kdbx-keyfile-emptypw.kdbx` (KeePassXC 2.7.10, 2026-12-07; empty password confirmed with "y"): AES-256, AES-KDF (13 043 478 rounds), one empty root group | **empty password** + key file `kdbx-keyfile-emptypw.keyx` | `c1ba5146e01f02791844fa55b25a2e502fc363c84538bdb8a0813fa9f1b94be4` |
| `kdbx-keyfile-emptypw.keyx` | the same command | — | `9e18b2c201e1805cf6d9b532f6adbb638870bcf6324829e0d8236db429f2de8a` |
| `kdbx-recyclebin.kdbx` | `make-recyclebin.sh <empty folder>` then copied here (KeePassXC 2.7.10, 2026-12-08): groups Zeta, Alpha; entry "Alpha/Old login" added then removed with `keepassxc-cli rm`, which creates the recycle bin and moves the entry into it; then group Omega and entry Kept. KeePassXC named the groups in French ("Mots de passe" root, "Corbeille" bin) despite `LC_ALL=en_US` | **no password** + key file `kdbx-recyclebin.keyx` | `a4534636ada4ef639251d26d9ea28351d3faa084f674595f9def37f879cedb50` |
| `kdbx-recyclebin.keyx` | the same script | — | `016c4748871ac29c4829b2e08fe8e90a5f9ab754b435df3decbbe4e847065b36` |

Expected values from `keepassxc-cli db-info`: the two key-file files hold 1 group, 0 entries. `kdbx-recyclebin`, from
`keepassxc-cli export` and `ls -R`: root "Mots de passe" with groups in document order Zeta, Alpha, Corbeille, Omega
and entry Kept; `Meta/RecycleBinEnabled` True, `Meta/RecycleBinUUID` = the UUID of "Corbeille"
(`dxC+otSJSiO3SdvwGSikNA==`), which holds "Old login". `kdbx-keyfile-only` opens with
`--no-password -k …keyx`; `kdbx-keyfile-emptypw` opens with an empty password typed and `-k …keyx`, and refuses
`--no-password` ("invalid credentials"): the two composite keys differ (lesson K11). Used by
the app's `KeyFileUnlockTests` (an empty password field with a key file tries "no password", then the empty password:
LOT-023 part 2).
Not regenerated by `generate.sh`; the AES-KDF round count makes it too slow for the Linux engine tests (#68).
