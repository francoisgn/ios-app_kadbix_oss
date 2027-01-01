# Plan: lots, milestones, estimate

The plan, not the tracker: each lot gets an issue (`type: epic` for a milestone, one issue per lot) and the issue
is the source of truth for its state. The README progress table is generated from the issues.

Legend: **Diff.** = `difficulty:` label (routes the model tier, AGENTS.md §4) · **Host** = needs the Mac
(`needs: host`) · **Ext.** = can be labelled `external: ready` · **Est.** = agent working days (one focused
session ≈ 0.5 day), excluding the owner's review time.

## M1 — Engine reads KDBX 4.x (Linux, no UI)

| Lot | What | Area | Diff. | Depends | Host | Ext. | Est. |
|---|---|---|---|---|---|---|---|
| LOT-001 | File preamble: signatures, version (done in bootstrap) | format | easy | — | | | ✅ |
| LOT-002 | Outer header TLV + variant dictionary (read, preserve unknown items, G4/G5) | format | medium | 001 | | ✓ | 1 |
| LOT-003 | `CryptoBackend`: SHA-256/512, HMAC, random, AES-256-CBC + block; Apple and Linux backends, same tests | crypto | medium | — | | | 1.5 |
| LOT-004 | ChaCha20 (raw, RFC 8439) and Salsa20, with their vectors | crypto | medium | 003 | | ✓ | 1 |
| LOT-005 | Argon2d/id (RFC 9106), SIMD + lanes, vectors, benchmark against the budget | crypto | hard | 003 | | | 3 |
| LOT-006 | AES-KDF (gap G2: forum question + black-box first) | crypto | medium | 003, G2 | | | 1 |
| LOT-007 | Composite key: password, key files (32-byte, hex, hashed; XML v2 after G3) | crypto | medium | 003 | | ✓ | 1 |
| LOT-008 | HMAC block stream, header hash/HMAC, payload decryption, GZip (system zlib) | format | hard | 002–007 | | | 2 |
| LOT-009 | Inner header, binaries pool, inner stream (protected values, G10) | format | medium | 008 | | | 1 |
| LOT-010 | XML model, streaming parser (`XMLParser`): groups, entries, history, meta, 4.1 items, unknown elements kept | format | hard | 009 | | | 3 |
| LOT-011 | Fixtures generator + first black-box files from KeePass/KeePassXC (throwaway passwords) | format | medium | — | ✓ | | 1 |
| LOT-012 | Fuzz/property tests: no crash on any input; memory ceiling test for AutoFill (streaming) | format | medium | 010 | | ✓ | 1.5 |

## M2 — Engine writes, merges, and proves it

| Lot | What | Area | Diff. | Depends | Host | Ext. | Est. |
|---|---|---|---|---|---|---|---|
| LOT-013 | Streaming XML writer + serialiser (4.0/4.1 rule G8), byte-preserving unknown content | format | hard | 010 | | | 3 |
| LOT-014 | Model edits: create/move/delete, history, recycle bin, custom icons, tags, attachments | format | medium | 013 | | ✓ | 2 |
| LOT-015 | Round-trip conformance gate with KeePass and KeePassXC (release blocker) | format | medium | 013, 011 | ✓ | | 1.5 |
| LOT-016 | Merge (synchronisation by UUID and times, deleted objects) | format | hard | 014 | | | 2.5 |
| LOT-017 | TOTP/HOTP (RFC 6238/4226), the three attribute conventions (G11) | format | easy | 010 | | ✓ | 1 |
| LOT-018 | KDBX 3.1 read (G1: kdbx_4.html deltas + black-box) | format | medium | 008 | | | 1.5 |
| LOT-019 | Twofish read (plugin cipher in KeePass, native in KeePassXC; G14) | crypto | medium | 003 | | ✓ | 1 |

## M3 — The app opens and reads (TestFlight alpha)

| Lot | What | Area | Diff. | Depends | Host | Ext. | Est. |
|---|---|---|---|---|---|---|---|
| LOT-020 | App target, folder-synchronized project (ADR 0005), CI app job (iPhone + iPad simulators) | app | medium | — | ✓ | | 1 |
| LOT-021 | Design system: Liquid Glass rules, symbols, app icon, decision table per screen (tokens when a screen needs one) | app | medium | 020 | ✓ | | 1.5 |
| LOT-022 | Files app: pick, bookmarks, coordinated read, recent databases | storage | medium | 020 | ✓ | | 1.5 |
| LOT-023 | Unlock: password, key file, Face ID/Touch ID via Keychain, auto-lock, app-switcher privacy | security | hard | 022, M1 | ✓ | | 2.5 |
| LOT-024 | Browse + search: adaptive root (TabView ↔ NavigationSplitView), iPad windows, iPhone Duo fold handoff | app | hard | 023 | ✓ | | 3 |
| LOT-025 | Entry detail: copy with expiry, reveal, TOTP ring, attachments preview, URL open (two parts; part 1 taken before 024, owner feedback F2 #115) | app | medium | 024 (part 2: 017) | ✓ | | 1.5 |
| LOT-026 | Accessibility + localisation (EN/FR first), Dynamic Type, VoiceOver, Reduce Transparency | app | medium | 025 | ✓ | ✓ | 1.5 |

## M4 — AutoFill

| Lot | What | Area | Diff. | Depends | Host | Ext. | Est. |
|---|---|---|---|---|---|---|---|
| LOT-030 | Credential provider extension: passwords, one-time codes, identity store sync | autofill | hard | M3 | ✓ | | 3 |
| LOT-031 | Memory guard: KDF memory pre-flight, quick-unlock in extension, measured on devices | autofill | hard | 030 | ✓ | | 1.5 |
| LOT-032 | Provider matrix on devices: iCloud, Dropbox, OneDrive, Google Drive (write-back, stale copies) | storage | medium | 022 | ✓ | ✓ | 1.5 |

## M5 — Edit and save safely (TestFlight beta)

| Lot | What | Area | Diff. | Depends | Host | Ext. | Est. |
|---|---|---|---|---|---|---|---|
| LOT-040 | Edit screens: entry, group, generator (passwords, passphrases) | app | medium | M2, M3 | ✓ | | 2.5 |
| LOT-041 | Write protocol (ADR 0004): verify, backup, coordinated replace, read back | storage | hard | 040 | ✓ | | 2 |
| LOT-042 | Conflict detection + merge UI ([spec](lots/LOT-042-merge-screen.md)), offline last-known-good copy | storage | hard | 041, 016 | ✓ | | 2 |
| LOT-043 | New database wizard (Argon2id, sane parameters for mobile and AutoFill) | app | easy | 041 | ✓ | ✓ | 1 |
| LOT-044 | Unsaved changes kept, encrypted, when a vault locks during a conflict ([spec](lots/LOT-044-keep-unsaved.md), #398); its store of copies then serves #397 | storage | hard | 042 | ✓ | | 1.5 |

## M6 — 1.0 on the App Store

| Lot | What | Area | Diff. | Depends | Host | Ext. | Est. |
|---|---|---|---|---|---|---|---|
| LOT-050 | Passkeys (KeePassXC convention G12), register + assert | autofill | hard | M4 | ✓ | | 3 |
| LOT-051 | Credential exchange import/export (iOS 26) | autofill | medium | M5 | ✓ | | 1.5 |
| LOT-052 | Performance pass against `docs/PERFORMANCE.md`, Instruments on the oldest supported device | app | medium | M5 | ✓ | | 1.5 |
| LOT-053 | Threat model, security review by a different strong model, external crypto review | security | hard | M5 | | | 2 + external |
| LOT-054 | App Store: icon (Icon Composer), screenshots iPhone/iPad/Duo, privacy label (no data collected), review notes | app | medium | M5 | ✓ | | 1.5 |

## M7 — macOS app (after 1.0, ADR 0008)

| Lot | What | Area | Diff. | Depends | Host | Ext. | Est. |
|---|---|---|---|---|---|---|---|
| LOT-070 | macOS destination of the app target, shared views compile, Mac-specific adapters | app | medium | M6 | ✓ | | 2 |
| LOT-071 | Mac UI: windows, sidebar, menu bar commands, keyboard shortcuts, Liquid Glass on macOS | app | hard | 070 | ✓ | | 3 |
| LOT-072 | macOS AutoFill credential provider extension | autofill | hard | 070, M4 | ✓ | | 2.5 |
| LOT-073 | Mac App Store: icon, screenshots, review notes, notarised build | app | medium | 071, 072 | ✓ | | 1.5 |

## Later (not planned yet)
YubiKey challenge-response (NFC/USB-C, needs a dependency decision) · WebDAV/SFTP ·
widgets/Control Center · Apple Watch codes · field references `{REF:}`.

## Estimate

| Milestone | Agent days | Calendar (owner reviewing ~1 h/day, 2–3 parallel sessions) | Confidence |
|---|---|---|---|
| M1 engine reads | ≈ 17 | 4–6 weeks | 🟠 Argon2 speed and gaps G2/G3 are the risks |
| M2 engine writes + merge | ≈ 13 | 3–4 weeks (overlaps M3) | 🟠 byte-preserving writer |
| M3 app reads → TestFlight alpha | ≈ 13 | 3–4 weeks | 🟢 |
| M4 AutoFill | ≈ 6 | 2 weeks | 🟠 device memory limits |
| M5 edit + save → TestFlight beta | ≈ 9 | 2–3 weeks | 🟠 provider write-back quality |
| M6 1.0 App Store | ≈ 9.5 + external review | 3–5 weeks + review lead time | 🟠 external audit timing and funding |
| **Total to iOS 1.0** | **≈ 67.5 agent days** | **≈ 4–6 months to 1.0**, alpha in ≈ 2 months | |
| M7 macOS app | ≈ 9 | 3 weeks after 1.0 | 🟢 shared engine and views |

Assumptions: Mac sessions available for every `Host ✓` lot; no lot runs more than 3 review rounds; the forum
answers G2/G3 or black-box closes them. Out of pocket: Apple Developer Program (owned); external crypto review
(paid, or funded: NLnet/NGI-type grants fund this kind of open-source security work, to be checked).
