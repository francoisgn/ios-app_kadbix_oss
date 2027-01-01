# Architecture

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/architecture-dark.svg">
  <img src="diagrams/architecture.svg" alt="What Kadbix is made of: the app (screens, models, security, storage, AutoFill placeholder), the KDBXKit engine (storage, database, crypto), and outside the repository the Files app, Apple crypto and Belayline">
</picture>

The diagram shows what is built. The table also covers what is planned: AutoFill.

| Part | Responsibility | Never |
|---|---|---|
| `KDBXKit` (Swift package) | KDBX read/write (3.1 read, 4.0/4.1 read-write), crypto, model, merge, TOTP; the write protocol of ADR 0004 (`VaultWriter`), the file of a new vault (`VaultCreator`, LOT-043) over storage protocols (`VaultFile`, `VaultBackupStore`); the backups, written by `DirectoryBackupStore` into a folder of the app's private container it is given (`storage.backups_in_engine`); in the same way, the unsaved changes of a vault in conflict (`KeptChangesStore`, LOT-044: built, not used by the app yet) | imports SwiftUI/UIKit; touches the user's vault file (only through the app's `VaultFile`), any file outside the folders it is given, or the network |
| Storage layer (app) | Files app access, bookmarks, coordination: implements `VaultFile`; chooses the backup folder (file protection, excluded from device backups); conflict merge | parses or encrypts (delegates to KDBXKit) |
| App (SwiftUI) | unlock, browse, search, edit, settings; adaptive layouts | holds format or crypto logic |
| AutoFill extension | fill passwords, one-time codes, passkeys | derives a key that would exceed its memory budget |

Rules: dependencies point inward (app → storage → KDBXKit); the extension reuses the same storage and engine
code, never a copy; anything testable lives in `KDBXKit` and is tested on Linux.

## Functional flows

What the app does today: the first diagram of the [README](../README.md#how-it-works). The two flows below are the
target; not built yet: the local copy and the last-known-good copy, attachments on the
entry screen, and everything in AutoFill.

![Open, unlock, fill: pick a file once, bookmark and coordinated read, unlock by password, key file or Face ID, derive and decrypt with HMAC verification, browse; in AutoFill, a memory pre-flight either fills or explains that the KDF is too heavy](diagrams/flow-unlock-autofill.svg)

![Save without losing anything: if the remote file changed, merge first; serialise, decrypt and compare in memory, back up the previous file, replace with coordination, read back and verify; any failure leaves the original untouched](diagrams/flow-save-sync.svg)

Diagram sources: `functional` and `architecture` come from `docs/diagrams/gen.py` ([how](diagrams/README.md)). The two
flows: `docs/diagrams/flow-*.json` → scenes `*.excalidraw` (`python3 .harness/scripts/diagrams-render.py --engine
builtin <name>`), editable on excalidraw.com; the SVGs are native Excalidraw exports (sketch style, Excalifont),
produced offline by [tooling/diagrams](../tooling/diagrams/README.md) and stamped (`diagrams-render.py --stamp <name>`).
