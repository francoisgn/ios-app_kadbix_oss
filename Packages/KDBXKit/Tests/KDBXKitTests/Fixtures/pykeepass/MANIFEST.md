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

## Verification (keepassxc-cli 2.7.6, QT_QPA_PLATFORM=offscreen, independent of pykeepass)

All four files open: `db-info` reports the cipher and KDF above (AES 256-bit / ChaCha20 256-bit; Argon2d / Argon2id / AES);
`ls -R` shows the group tree and both root entries plus "Empty password entry"; `show -s -a otp` returns the otpauth URI;
`show -s -a "Recovery code"` returns RC-0001-0002; the TimeOtp-* fields read back; `attachment-export --stdout` prints
`Attachment payload: synthetic, 1 line.`. Compression flag and history item checked by re-reading with pykeepass.
The keyfile variant makes keepassxc-cli warn "old key file format" (a raw 32-byte key file is a legacy format); it still opens.
