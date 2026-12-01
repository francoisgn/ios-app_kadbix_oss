# 0004 — Storage through the Files app, atomic writes, merge

**Status:** Accepted — 2026-12-01 (owner)

## Context
Users keep their `.kdbx` on iCloud Drive, Dropbox, OneDrive, Google Drive, Nextcloud, a USB drive… Embedding each
vendor's SDK means OAuth apps, secrets, network code and a maintenance load per vendor. Sync corruption and
conflict copies are the top complaint about existing clients (docs/research/AUDIT.md §4).

## Decision
- Files are opened with the system document picker (`fileImporter`) and kept as **security-scoped bookmarks**;
  every read and write goes through `NSFileCoordinator`. Any provider that ships a File Provider extension works.
- **Write protocol**: serialise → decrypt and verify the new bytes in memory → keep a local backup of the previous
  file → replace through file coordination → read back and verify → only then report success.
- **Conflicts**: before saving, compare the file's version/modification date with the one we opened; if it moved,
  load it and **merge** by entry UUID and modification times (keepass.info synchronisation rules), never overwrite.
- A local, encrypted last-known-good copy allows offline unlock.
- Provider-specific behaviour (stale copies, offline, write-back) is recorded in docs/research/PLATFORM.md.

## Alternatives rejected
| Option | Why not |
|---|---|
| Dropbox/OneDrive/Google SDKs | Secrets and OAuth apps to maintain, network code, paywall bait in other apps |
| WebDAV/SFTP built in | Later, as a lot, if users ask; Files-app providers already cover Nextcloud and most NAS |

## Consequences
- We depend on each vendor's File Provider quality; LOT-030 tests each one on a device and documents it.
