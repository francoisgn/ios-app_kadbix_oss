# pykeepass fixtures (synthetic, no real data)

Generator: pykeepass 4.2.0 (PyPI, used only as a black-box tool; none of its code or tests is in this repository), Python 3.13.
Script lives outside the repo. KDBX 4.0 for every file (preamble major.minor read with `struct`: 4.0).
Password for every file: `kadbix-fixture-1`. KDF cost is low on purpose.
Argon2: iterations 2, memory 1048576 bytes (1 MiB; keepassxc-cli shows "1024 KB"), parallelism 2, version 0x13, 32-byte random salt.
AES-KDF: 1000 rounds, 32-byte random seed.

Content (identical in each file): groups Root > Banking > Nested; root entries "Sample login" (alice@example.invalid,
correct-horse-battery-staple, https://example.invalid/login, notes with Unicode `é à ü ß 日本語 🔐`, protected "Recovery code",
protected "otp" otpauth URI, tags web;sample, attachment note.txt) and "KeePass TOTP fields" (bob, `p@ss w0rd with spaces`,
protected TimeOtp-Secret-Base32, TimeOtp-Length=8, TimeOtp-Period=60, TimeOtp-Algorithm=HMAC-SHA-256, one history item with
password `first-password-before-edit`); Banking has "Empty password entry" (carol, empty password).

| File | Cipher | KDF | Compression | Key components | SHA-256 |
|---|---|---|---|---|---|
| kdbx40-argon2d-aes.kdbx | AES-256 | Argon2d (2 it, 1 MiB, p=2) | GZip | password | 15af0fc1ce6ed02e636c8ae516c9db061ac4c0be4176ae8523d5e3280087e58c |
| kdbx40-argon2id-chacha20.kdbx | ChaCha20 | Argon2id (2 it, 1 MiB, p=2) | GZip | password | 22aa4d4d40e8f09789098f25ef5e744113c50caadd05d4bbd344ae35defb6a02 |
| kdbx40-aeskdf-aes-nocompress.kdbx | AES-256 | AES-KDF (1000 rounds) | none | password | ac340a145968c3d06e81189631cd869ede180ce36ccc6a4e96d4c27e52f6df8d |
| kdbx40-argon2d-chacha20-keyfile.kdbx | ChaCha20 | Argon2d (2 it, 1 MiB, p=2) | GZip | password + kdbx40-argon2d-chacha20-keyfile.key (32 random raw bytes, SHA-256 ad09f7c3ea53e46322e96d60ad9a9b8e16489575e50f83a348ae1a145314d3ef) | b264aa0f6f2ad15443cb16541144fdb44ffab1b211c2c7eee24b3927c137c892 |
| kdbx40-aeskdf-twofish-nocompress.kdbx | Twofish-256 CBC (UUID AD68F29F…, G14) | AES-KDF (1000 rounds) | none | password | 6e7b17e56a2e9c07f741e41b71403a58532fd43f9bd17e6697515d29867947e6 |

## Verification (keepassxc-cli 2.7.6, QT_QPA_PLATFORM=offscreen, independent of pykeepass)

The four files above the Twofish one open: `db-info` reports the cipher and KDF above (AES 256-bit / ChaCha20 256-bit; Argon2d / Argon2id / AES);
`ls -R` shows the group tree and both root entries plus "Empty password entry"; `show -s -a otp` returns the otpauth URI;
`show -s -a "Recovery code"` returns RC-0001-0002; the TimeOtp-* fields read back; `attachment-export --stdout` prints
`Attachment payload: synthetic, 1 line.`. Compression flag and history item checked by re-reading with pykeepass.
The keyfile variant makes keepassxc-cli warn "old key file format" (a raw 32-byte key file is a legacy format); it still opens.

## Twofish file (LOT-019, KDBX-NOTES G14, #60)

pykeepass cannot write Twofish, and keepassxc-cli cannot choose a cipher, so `kdbx40-aeskdf-twofish-nocompress.kdbx`
was made in three steps, with throwaway tooling outside the repository: (1) the payload of
`kdbx40-aeskdf-aes-nocompress.kdbx` was decrypted (Python `hashlib`/`hmac` and pycryptodomex AES, from the facts of
docs/specs/README.md §1.2 and G2; the header HMAC checked), re-encrypted with Kadbix's `Twofish.cbcEncrypt` (same key
and IV, PKCS#7), and the file rebuilt with cipher UUID AD68F29F-576F-4BB9-A36A-D47AF965346C and new header hash, header
HMAC and block HMACs; (2) keepassxc-cli 2.7.6 opened it (`db-info`: "Cipher: Twofish 256-bit", "KDF: AES (1000
rounds)"; `ls -R` lists every entry), while the same file with the UUID's last byte changed was refused ("Unsupported
cipher") and with the AES UUID failed to decrypt; (3) `keepassxc-cli add -u dave <file> "Added by keepassxc-cli"`
re-saved it. The committed file is that KeePassXC-written version (new master seed, IV and AES-KDF seed, KDBX 4.0, no compression):
content as above plus root entry "Added by keepassxc-cli" (user dave, no password); `db-info` and `ls -R` re-checked
after the save.
