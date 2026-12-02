# Fixtures written by KeePassXC 2.7.6 (black box)

Generated on 2026-12-02 in a Linux cloud session with `keepassxc-cli` 2.7.6 (Ubuntu package), ADR 0002 §1: files
produced by a reference application, analysed as bytes. **Synthetic data, throwaway credentials.** Password of every
password-protected file: `kadbix-fixture-1`.

| File | Version | Cipher | KDF | Key | Content | SHA-256 |
|---|---|---|---|---|---|---|
| `password.kdbx` | 3.1 | AES 256-bit | AES (4838709 rounds) | password | full content (see below) | `98eb154902a5fe37…` |
| `password-and-keyfile.kdbx` | 3.1 | AES 256-bit | AES (4109589 rounds) | password + key file `password-and-keyfile.keyx` | full content | `2ef5393e29a5b244…` |
| `keyfile-only.kdbx` | 3.1 | AES 256-bit | AES (5263158 rounds) | key file `keyfile-only.keyx` only | empty database | `03cb73679653d7e2…` |
| `empty.kdbx` | 3.1 | AES 256-bit | AES (5882353 rounds) | password | empty database | `a3dcd039599cd2a1…` |

Key files: `*.keyx` are XML key files version 2.0 written by KeePassXC (gap G3).
`password.expected.xml`: `keepassxc-cli export` of `password.kdbx` (plaintext XML as KeePassXC renders it), the
expected content for the parser lots.

## Content of the full-content files
- Groups: Root › Banking › Nested.
- "Sample login": user `alice@example.invalid`, password `correct-horse-battery-staple`, URL `https://example.invalid/login`,
  notes with non-ASCII text, tags `web;sample`, protected custom fields `Recovery code` and `otp` (otpauth URI,
  KeePassXC TOTP convention), attachment `note.txt` (`Attachment payload: synthetic, 1 line.`).
- "KeePass TOTP fields": user `bob`, password `p@ss w0rd with spaces`, `TimeOtp-Secret-Base32` (protected),
  `TimeOtp-Length` 8, `TimeOtp-Period` 60, `TimeOtp-Algorithm` HMAC-SHA-256 (KeePass TOTP convention), one history item.
- Banking › "Empty password entry": user `carol`, empty password.

## What these files cover
KeePassXC 2.7.6's CLI writes **KDBX 3.1 with AES-KDF and AES-256** (it offers no cipher/KDF choice): fixtures for gaps
G1 (3.1 layout), G2 (AES-KDF) and G3 (key file v2). KDBX 4.x variants: `../pykeepass/`. Files written by KeePass
2.62 itself (owner, LOT-011) are the second, authoritative check.

## How they were made
Built with `db-create`, `mkdir`, `add`, `edit`, `attachment-import`, then exported, extended with the custom fields
and re-imported (`import` needs `ProtectInMemory="True"` on plain-XML values; `Protected="True"` crashes 2.7.6).
