# Architecture

![Kadbix architecture: the SwiftUI app and the AutoFill extension use KDBXKit (format, crypto, model) and a storage layer over the Files app providers; KDBXKit uses Apple frameworks on device and implements the official specs](diagrams/architecture.svg)

| Part | Responsibility | Never |
|---|---|---|
| `KDBXKit` (Swift package) | KDBX read/write (3.1 read, 4.0/4.1 read-write), crypto, model, merge, TOTP; the write protocol of ADR 0004 (`VaultWriter`) over storage protocols (`VaultFile`, `VaultBackupStore`); the backups, written by `DirectoryBackupStore` into a folder of the app's private container it is given (`storage.backups_in_engine`) | imports SwiftUI/UIKit; touches the user's vault file (only through the app's `VaultFile`), any file outside the backup folder it is given, or the network |
| Storage layer (app) | Files app access, bookmarks, coordination: implements `VaultFile`; chooses the backup folder (file protection, excluded from device backups); conflict merge | parses or encrypts (delegates to KDBXKit) |
| App (SwiftUI) | unlock, browse, search, edit, settings; adaptive layouts | holds format or crypto logic |
| AutoFill extension | fill passwords, one-time codes, passkeys | derives a key that would exceed its memory budget |

Rules: dependencies point inward (app → storage → KDBXKit); the extension reuses the same storage and engine
code, never a copy; anything testable lives in `KDBXKit` and is tested on Linux.

## Functional flows

![Open, unlock, fill: pick a file once, bookmark and coordinated read, unlock by password, key file or Face ID, derive and decrypt with HMAC verification, browse; in AutoFill, a memory pre-flight either fills or explains that the KDF is too heavy](diagrams/flow-unlock-autofill.svg)

![Save without losing anything: if the remote file changed, merge first; serialise, decrypt and compare in memory, back up the previous file, replace with coordination, read back and verify; any failure leaves the original untouched](diagrams/flow-save-sync.svg)

Diagram sources: `docs/diagrams/*.json` → scenes `*.excalidraw` (`python3 .harness/scripts/diagrams-render.py --engine
builtin <name>`), editable on excalidraw.com; the SVGs are native Excalidraw exports (sketch style, Excalifont),
produced offline by [tooling/diagrams](../tooling/diagrams/README.md) and stamped (`diagrams-render.py --stamp <name>`).
