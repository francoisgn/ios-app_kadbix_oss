# 0003 — Engine dependencies and cryptography

**Status:** Accepted — 2026-12-01 (owner)

## Context
`KDBXKit` must build and be tested on Linux (fast, cheap CI, cloud agent sessions) and ship on iOS with no
third-party code (attack surface, supply chain, licences). KDBX needs SHA-256/512, HMAC-SHA-256, AES-256 (CBC and
the block function for AES-KDF), ChaCha20 (raw stream, not the AEAD), Salsa20, Twofish (read), Argon2d/id, GZip.

## Decision
| Need | On Apple platforms | On Linux (CI only) |
|---|---|---|
| SHA-2, HMAC, secure random | CryptoKit | `swift-crypto` (Apple, Apache-2.0), linked **only** when building for Linux (`condition: .when(platforms: [.linux])`) |
| AES-256 CBC / block | CommonCrypto (hardware AES) | `swift-crypto` `_CryptoExtras`: `AES._CBC` (with `noPadding`) and `AES.permute` (single block), verified in LOT-003 on 5.2.0 |
| ChaCha20 raw, Salsa20, Twofish (read only: a plugin cipher in KeePass) | Swift, from RFC 8439 / Salsa20 spec / Twofish paper, with their test vectors | same code |
| Argon2d/id | Swift from RFC 9106 with its vectors, SIMD + parallel lanes; performance budget in `docs/PERFORMANCE.md` | same code |
| GZip | system zlib (`libz`, part of iOS/macOS) through a system-library target | system zlib |
| XML | Foundation `XMLParser` (streaming, low memory: required by AutoFill) and our own streaming writer | FoundationXML |

Crypto is reached through one internal protocol (`CryptoBackend`), two implementations, the same tests on both.

## Alternatives rejected
| Option | Why not |
|---|---|
| libsodium / OpenSSL / CryptoSwift | Third-party code in the app; CryptoSwift is slow for AES-KDF |
| Reference Argon2 C code vendored now | Kept as the fallback if the Swift version misses its budget (a new ADR) |
| DOM XML parser | AutoFill out-of-memory kills (KeePassium issue 353, docs/research/AUDIT.md) |

## Consequences
- The app binary contains only Apple frameworks and our code. `Package.resolved` is not committed (`.gitignore`);
  CI resolves the exact pin in `Package.swift`.
- On Apple platforms SwiftPM still resolves (fetches) `swift-crypto` and its dependency `swift-asn1`, but never
  links them. Known consequence: an offline Apple build needs a package cache that has already resolved them.
- Our own Argon2/ChaCha20/Twofish need vectors, fuzzing and an external review before 1.0.
