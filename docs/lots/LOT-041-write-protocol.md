# LOT-041: Write protocol (verify, backup, coordinated replace, read back)

- **Module / layer:** engine (`Packages/KDBXKit/Sources/KDBXKit/Storage/`, part 1), app storage layer (part 2), app UI (part 3)
- **Model:** Claude Opus 5.5 (kadbix.cloud.lot.041) → reviewer: Fable 5.2 (3 rounds, round 3 APPROVED on #208)
- **Difficulty:** hard (three layers: split into three parts, one PR each)
- **Issue:** #40  ·  **Depends on:** LOT-013 (#22, merged: `KDBXDatabase.save`), LOT-022 (bookmarks); #39 (LOT-040) by
  the plan, ordering lifted by the owner (chat 2026-12-15: entry editing now; LOT-040 part 1 runs in parallel)

## Summary
Saving must never lose the vault (AGENTS.md §0). ADR 0004 fixes the order: serialise → decrypt and verify the new
bytes in memory → keep a local backup of the previous file → replace through file coordination → read back and
verify → only then report success; before saving, compare the file with the version that was opened and never
overwrite a change made elsewhere. This lot builds that protocol in three parts:

1. **Engine pipeline (this PR).** `VaultWriter` runs the steps over two small protocols, `VaultFile` (the user's file)
   and `VaultBackupStore` (the backups), with typed errors and a typed result, and `DirectoryBackupStore`, the
   folder-backed backup store (`storage.backups_in_engine`). Platform-independent, tested on Linux with in-memory
   implementations and a failure injected at each step, and the backup store on a temporary folder.
2. **Apple coordinated replace.** The app's `VaultFile` over a security-scoped bookmark: `NSFileCoordinator`
   (`.forReplacing`) around the steps (c) to (f), a file presenter while the vault is open, `startAccessing…`/`stop…`
   balanced, provider quirks; the backup folder per vault in the app's container (file protection, excluded from
   device backups) handed to `DirectoryBackupStore`. Compile-check on Linux, then verified on
   the Mac and on devices (`needs: host`, LOT-032 provider matrix).
3. **UI.** Save state (saving, saved, failed), one message per error below, "Restore as a new vault" and "Delete" on
   the backups (owner note on #40, Properties #93), and the conflict handed to LOT-042 (merge).

## Sources
- ADR 0004 (`docs/adr/0004-storage-through-files-app.md`) "Write protocol" (the order of the steps), "Conflicts"
  (compare before saving, merge, never overwrite), "security-scoped bookmarks", "every read and write goes through
  `NSFileCoordinator`".
- docs/research/PLATFORM.md §4 "Design for Kadbix": record modification date and content hash at open; re-read and
  compare before save; write atomically through `NSFileCoordinator` `.forReplacing`, then re-read and verify the bytes
  landed ("silent failure seen on Google Drive": a coordinated write reports success and the file does not change).
- docs/research/AUDIT.md §4 item 4 (interrupted remote writes: temp-then-replace with backup), AUDIT-KeeForge F-M1
  (re-decrypt every produced file: lesson K6), F-M2 (backups made with an old key: lesson K7); lesson K2.
- LOT-013 note on #40 (2026-12-08): the save must pass the `KDBXOpenOptions` the vault was opened with
  (`KDBXSaveOptions.readBack`), or a vault opened with raised limits is refused on save.
- Owner note on #40 (2026-12-06): backups listed per vault (date, size), "last 10, and none older than 90 days" as a
  proposal, since decided (2026-12-15, below), restore as a new vault only, in the app's container with complete file protection, excluded from
  device backups unless the user opts in.
- Owner decisions 2026-12-15 (docs/DECISIONS.md, [#40](https://github.com/francoisgn/ios-app_kadbix_oss/issues/40#issuecomment-7739277212)):
  `storage.conflict_rule` (the content decides), `storage.backup_retention` (last 10, none older than 90 days, the
  backup just written always kept), `storage.backups_in_engine` (the engine writes the backups in the app's container;
  the user's vault file only through the app's coordinated `VaultFile`).
- Foundation error codes mapped by `VaultStorageError(_:)`: Cocoa `NSFileWriteOutOfSpaceError`,
  `NSFileNoSuchFileError`, `NSFileReadNoSuchFileError`, `NSFileWriteNoPermissionError`, `NSFileReadNoPermissionError`,
  `NSFileWriteVolumeReadOnlyError`, `NSUbiquitousFileUnavailableError`, `NSUbiquitousFileNotUploadedDueToQuotaError`,
  `NSUbiquitousFileUbiquityServerNotAvailable` (FoundationErrors.h, https://developer.apple.com/documentation/foundation/cocoaerror/code);
  POSIX `ENOSPC`, `EDQUOT`, `ENOENT`, `EACCES`, `EPERM`, `EROFS`, `ETIMEDOUT`, `ENETDOWN`, `ENETUNREACH`, `EHOSTUNREACH`
  (`errno.h`).
- Apple, for part 2 (links in PLATFORM.md §4): `fileImporter` security-scoped URLs, `startAccessingSecurityScopedResource()`
  (leaking access disables further bookmarks until relaunch), `NSFileCoordinator`, `NSFilePresenter`.

## Behaviour (part 1)
`VaultWriter(file:backups:retention:now:).save(_:key:options:expected:)`; each step cites ADR 0004 "Write protocol"
unless noted.

| Step | What | On failure (`VaultWriteError`) | The vault file |
|---|---|---|---|
| (a) serialise | `KDBXDatabase.save` (LOT-013), KDF included, before any lock is taken | `.serialization(KDBXSaveError)` | not read, not touched |
| (b) verify in memory | inside `KDBXDatabase.save`: header fields, header SHA-256 and HMAC, block HMACs, decrypt to the exact payload, parse within `options.readBack`, and now the **census** of the parsed model equal to the saved model's (`DatabaseCensus`: UUIDs of groups, entries, history items in order, each group's entry and child-group counts (the tree's shape), field and attachment names, history counts, deleted objects, custom icons; lesson K6). No second KDF: the keys of the save are reused | `.serialization(.verification(…))`, `.serialization(.structureMismatch)` | not touched |
| — exclusive access | `VaultFile.withExclusiveAccess` wraps (c)–(f) and the retention (part 2: one coordinated write) | `.access(VaultStorageError)` | not touched |
| (c) conflict ("Conflicts") | read the file; its fingerprint (size + SHA-256) must equal `expected` (recorded at open, or returned by the previous save) | `.currentFileUnreadable(…)`; `.conflict(found:)`, typed, for LOT-042 to merge | never overwritten |
| (d) backup | `VaultBackupStore.add(previous bytes, created: now)`, then `contents(of:)` must give the previous bytes back; when the newest backup already holds those bytes, compared byte for byte (a save that failed after its backup), it is reused instead, and a newest backup that cannot be read is not reused; a new backup that does not read back (throws or differs) is removed, best effort. Both keep repeated failures from pushing distinct older versions out of the retention | `.backup(…)` (disk full: `.noSpace`); `.backupNotVerified` | not touched |
| (e) replace ("replace through file coordination") | `VaultFile.replace(with:)`, atomic by contract | `.replace(…)`: disk full `.noSpace`, provider refusing `.notPermitted`, other `.failed(domain code)` | as it was (atomic) |
| (f) read back ("read back and verify") | read again; the bytes must equal the bytes verified in (b) | `.readBack(.unreadable(…))`; `.readBack(.mismatch(previousIntact:))` | **Not untouched: the replace has happened.** Dropped write (`mismatch(previousIntact: true)`): the previous bytes. Other bytes landed: the previous bytes are put back, still inside the access, and read back; restored (`previousIntact: true`): the previous bytes; restore failed (`previousIntact: false`): whatever the provider kept, the new or garbled bytes. Unreadable read-back (`.unreadable`): unknown, most likely the new bytes (the replace reported success); nothing is written over a file that cannot be read. It means "the file reads as the previous file": a provider can serve a stale read (PLATFORM.md §4), so on a remote provider it is what the read saw, to verify on devices in LOT-032. The backup holds the previous file in every case |
| retention | after success, still inside the exclusive access: remove the backups `BackupRetention` expires (default: last 10, none older than 90 days, `storage.backup_retention`), never the one just made | not an error: `VaultWriteResult.retentionFailure` | saved |

Success returns `VaultWriteResult`: the new fingerprint (the `expected` of the next save), the backup made, the
backups removed, a retention failure if any. "Only then report success": the result exists only after (f).

**Conflict.** The fingerprint holds size, SHA-256 and modification date; the bytes decide. A modification date that
moved over the same bytes is not a conflict: some providers touch the date on download, and treating that as a
conflict would send every such save to the merge. Bytes that changed with the same date are a conflict. Owner
decision `storage.conflict_rule`.

**Errors the app adapter reports** (`VaultStorageError`, no path, no content): `.notFound`, `.noSpace` (disk or
quota full), `.notPermitted` (read-only, permission, access lost: a provider refusing the write), `.unavailable`
(offline, not downloaded, timed out; iCloud item not available or server unreachable), `.failed(domain code)`.
`VaultStorageError(_:)` maps Cocoa and POSIX errors by `NSError.domain` only (on Linux `as? CocoaError` matches any
domain), the codes listed under "Sources"; an underlying error is looked at when the outer one maps to nothing.
`NSFileReadUnknownError` stays `.failed`: it says nothing about the cause.

**Memory.** Peak of a save = the peak of `KDBXDatabase.save` (LOT-013, measured) plus about three copies of the file
(new bytes, previous bytes kept for the backup and a restore, and one transient read: the backup read back in (d),
released before the replace, or the file read back in (f)): 293 KB each for the 5 000-entry benchmark file. The
fingerprint hashes the bytes where they lie (no array copy). The census adds two arrays of UUIDs and key names (well under the model's own size). Budget
(docs/PERFORMANCE.md "Save … ≤ 500 ms after KDF"): the census walk is linear and small; the storage steps are I/O,
measured on device in part 2.

**Concurrency.** Synchronous: the app calls it off the main actor. `VaultWriter` is not `Sendable` (it holds
`any VaultFile` and `any VaultBackupStore`): the app builds it inside the background task that runs the save, never
on the main actor to hand it over. The KDF runs before the file is locked, so a slow KDF never holds a coordinated
write. Two saves of one vault can overlap (two tasks, the app and an extension): `withExclusiveAccess` serialises
them, the retention included, so one save's retention never removes the backup another save returns (tested by
interleaving two writers).

**Backup store contract.** Every `add` creates a backup under a new id, unique in the store now and later, and never
overwrites or changes an existing one; `contents(of:)` gives the bytes added. The writer reads each new backup back
before the replace, so a store that loses or garbles it stops the save.

## Behaviour (part 2, to build)
- `VaultFile` over the bookmark: `withExclusiveAccess` = `startAccessingSecurityScopedResource()` (balanced) +
  `NSFileCoordinator.coordinate(writingItemAt:options: .forReplacing)`; `read`/`replace` use the URL the coordinator
  hands in (stored for the block's duration); `replace` writes atomically (`Data.write(options: .atomic)` or
  `FileManager.replaceItemAt`) and maps errors with `VaultStorageError(_:)`; the coordinator's own error → `.access`.
- Modification date: `URLResourceValues.contentModificationDate`. Fingerprint at open: the open path
  (`UnlockModel.openFile`, today a plain `Data(contentsOf:)` without coordination) reads under coordination and records
  `VaultFingerprint(contents:modificationDate:)`.
- The backup folder: one per vault in the app's private container, given to `DirectoryBackupStore` with
  `writingOptions: [.atomic, .completeFileProtection]`, the folder excluded from device backups
  (`URLResourceValues.isExcludedFromBackup`) unless the user opts in (owner note on #40).
- A file presenter while the vault is open, removed on backgrounding (PLATFORM.md §4).
- Verified on the Mac (unit tests of the adapter on a temporary folder) and on devices with iCloud Drive, Dropbox,
  OneDrive, Google Drive (LOT-032).

## Behaviour (part 3, to build)
One message per `VaultWriteError` case: disk full, provider refused, offline, conflict ("changed elsewhere": hand off
to LOT-042, the edit is kept in memory), read-back mismatch (with `previousIntact` false: "your previous vault is in
the backups"), backup failure. The edit is never discarded on a failure. Backups listed with date and size.

## Intended differences
- **Conflict by content, not by date.** ADR 0004 says "compare the file's version/modification date"; PLATFORM.md §4
  says "compare hash/modificationDate". Part 1 compares size and SHA-256 and records the date without deciding on it:
  a date-only change cannot lose data, and a content change with an unchanged date (coarse provider dates) must not
  be missed. Decided by the owner: `storage.conflict_rule`.
- **Read-back compares bytes, not a second decryption.** The bytes were decrypted and parsed in (b); equality of the
  landed bytes with them proves the file decrypts too, without a second KDF.

## Data and compatibility
No persisted field in part 1. `VaultFingerprint` is not `Codable` yet: if part 2 or 3 persists it (state restoration),
it gets a tolerant decoding then (CONVENTIONS.md §Persistence).

## Tests
`VaultWriterTests` and `VaultWriterBackupTests` (step (d) and retention; in-memory `VaultFile` and `VaultBackupStore`,
`VaultTestDoubles.swift`): happy path (steps in
order inside one access, the file opens with the same key to the edited model, another key fails, the backup is the
previous file); two saves in a row; a failure at each step before the replace with the file untouched: serialisation (no settings),
verification (read-back limits), current file unreadable, access refused, conflict (other file; same size with one
byte changed), backup (disk full, refused, listing failed, not reading back; newest backup of the same size with one
byte changed, or unreadable: not reused; unverified backups removed, so failed saves keep older versions), replace (disk full, refused, other: atomic, so untouched). After the replace, the read-back cases assert what the file
holds: dropped write and other bytes restored, the previous bytes; other bytes not restored, the garbled bytes;
unreadable, the new bytes (they open to the edit); the backup holds the previous file in each. a touched date is not a conflict; repeated failed saves then a success (one backup per distinct file, older versions kept); two overlapping saves with a
clock moved back (the second waits for the first's retention; both backups kept); retention (count, clock moved back,
failure reported). `VaultBackupTests`: the decided default (10, 90 days), retention by count and age, error mapping (by domain,
unreachable and iCloud codes, underlying error, nested, opaque; a POSIX code is never read as a Cocoa one).
`DirectoryBackupStoreTests` (temporary folder): add, list by date with sizes, contents, remove, foreign files ignored,
unique ids at the same instant, add never overwrites (a drawn UUID repeated), confined to its folder, missing folder,
a file in the folder's place, with the writer. `DatabaseCensusTests`: each kind
of drop and reorder, the tree's shape (an entry moved to the next group in the walk, a nested group made a sibling), a history item promoted to an entry, a 4 092-level tree counted on a 512 KiB stack (the census only: a full save of such a tree is #191; the small-stack thread never owns the tree, so the recursive free of a deep tree always happens on the test's thread). `KDBXSaveTests`:
`structureMismatch` at verification; every reference file still saves (the census holds on all of them).
Mutation-checked (each seen failing, then restored): conflict check, read-back compare, restore, retention exclusions (new backup, newest), hash compare, census compare, census history count, census group counts, recursive census walk, backup reuse, reuse on equal size only, backup read-back, removal of an unverified backup, underlying-error mapping,
unreachable mapping, default retention, never overwrite, folder confinement.
By hand (part 2): coordinated replace on each provider, disk full on device.

## Pending
- **Backups and key changes** (lesson K7): a master-key change must re-encrypt or delete the backups made with the old
  key. Not in part 1 (the pipeline saves with the key it is given); needs an issue for the key-change lot.
- Settled 2026-12-15 (docs/DECISIONS.md): conflict rule, backup retention, backups in the engine (ARCHITECTURE.md
  amended); backup naming is the store's own (`DirectoryBackupStore`).
- **New vault** (LOT-043): no previous file, so no conflict check and no backup; not handled by `VaultWriter` yet.

## Lessons
To carry at closing: the read-back after a replace must compare bytes and handle "success but nothing written"
(PLATFORM.md §4); a structural census catches a writer that drops content the byte-level read-back cannot see.
