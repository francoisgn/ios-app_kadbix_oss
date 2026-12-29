# LOT-041: Write protocol (verify, backup, coordinated replace, read back)

- **Module / layer:** engine (`Packages/KDBXKit/Sources/KDBXKit/Storage/`, part 1), app storage layer (part 2), app UI (part 3)
- **Model:** part 1 Claude Opus 5.5 (kadbix.cloud.lot.041) → reviewer: Fable 5.2 (3 rounds, round 3 APPROVED on #208);
  parts 2 and 3 Claude Opus 5.6 (kadbix.mac.lot.041) → reviewer: Fable 5.2
- **Difficulty:** hard (three layers: split into three parts, one PR each)
- **Issue:** #40  ·  **Depends on:** LOT-013 (#22, merged: `KDBXDatabase.save`), LOT-022 (bookmarks); #39 (LOT-040) by
  the plan, ordering lifted by the owner (chat 2026-12-15: entry editing now; LOT-040 part 1 runs in parallel)

## Summary
Saving must never lose the vault (AGENTS.md §0). ADR 0004 fixes the order: serialise → decrypt and verify the new
bytes in memory → keep a local backup of the previous file → replace through file coordination → read back and
verify → only then report success; before saving, compare the file with the version that was opened and never
overwrite a change made elsewhere. This lot builds that protocol in three parts:

1. **Engine pipeline (built, #208).** `VaultWriter` runs the steps over two small protocols, `VaultFile` (the user's file)
   and `VaultBackupStore` (the backups), with typed errors and a typed result, and `DirectoryBackupStore`, the
   folder-backed backup store (`storage.backups_in_engine`). Platform-independent, tested on Linux with in-memory
   implementations and a failure injected at each step, and the backup store on a temporary folder.
2. **Apple coordinated replace (built, with #268).** The app's `VaultFile` over a security-scoped bookmark: `NSFileCoordinator`
   (`.forMerging`) around the steps (c) to (f), a file presenter while the vault is open, `startAccessing…`/`stop…`
   balanced, provider quirks; the backup folder per vault in the app's container (file protection, excluded from
   device backups) handed to `DirectoryBackupStore`. Tested on the Mac's simulators; providers on devices in LOT-032.
3. **UI (built).** The Save button, the state of a save, one message per error, a way out of the wait, a vault moved while
   open. Not in it: the list of the backups (owner note on #40, Properties #93). The auto-lock that saves first (#254) and the
   record of a save cut short (#286) are in PR #287.

## Sources
- ADR 0004 (`docs/adr/0004-storage-through-files-app.md`) "Write protocol" (the order of the steps), "Conflicts"
  (compare before saving, merge, never overwrite), "security-scoped bookmarks", "every read and write goes through
  `NSFileCoordinator`".
- docs/research/PLATFORM.md §4 "Design for Kadbix": record modification date and content hash at open; re-read and
  compare before save; write atomically through `NSFileCoordinator` (`.forMerging`), then re-read and verify the bytes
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
them (part 2: `SaveExclusion` within the app, the file coordinator between processes), the retention included, so one save's retention never removes the backup another save returns (tested by
interleaving two writers).

**Backup store contract.** Every `add` creates a backup under a new id, unique in the store now and later, and never
overwrites or changes an existing one; `contents(of:)` gives the bytes added. The writer reads each new backup back
before the replace, so a store that loses or garbles it stops the save.

## Behaviour (part 2)
In `App/Kadbix/Storage/`; the engine's `VaultWriter`, `DirectoryBackupStore` and `VaultStorageError(_:)` are reused as
they are. The save is called by part 3.

- **`CoordinatedVaultFile`** (the engine's `VaultFile`). `withExclusiveAccess` = `startAccessingSecurityScopedResource()`
  (`SecurityScope`, balanced) + one `NSFileCoordinator.coordinate(writingItemAt:options: .forMerging)`: a
  program with the file open saves its changes first, and the comparison then sees them as a conflict. `read` and
  `replace` use the URL the coordinator hands in, kept for the block's duration; outside it both throw, so there is no
  uncoordinated way to the file. `replace` = `Data.write(options: .atomic)` (temporary file, then rename). Measured on macOS 27 and
  the iOS 27.3 simulator: the file's permissions are kept (a read-only file in a writable folder is replaced); the creation
  date and the extended attributes, Finder tags included, are not. `replaceItemAt` keeps them but can leave the original
  elsewhere when it fails (`NSFileOriginalItemLocationKey`), against the contract: not used, #280. In a provider's folder
  the mode means nothing to other users; the tags do. The
  coordinator's own error → `.access(…)`. It blocks its thread: built and used on a Dispatch queue, never in a plain
  `Task`: a thread of Swift's cooperative pool must not block. Seen once: a test run with blocking tests on that pool
  hung (the cause was not isolated; the review did not reproduce it with coordination alone).
- **A file that is not a KDBX file is refused on its first 12 bytes** (`VaultFileSnapshot(opening:)`, the engine's
  `FileSignature`), inside the coordinated read and before the full read: the picker accepts any file, and the bytes are
  no longer mapped.
- **`SaveExclusion`: one save at a time in the app.** NSFileCoordinator.h (iOS 27 SDK) exempts from waiting "different
  instances instantiated with the same NSFilePresenter", and every save takes the open vault's. Seen before the fix: of two
  interleaved saves, one returned a success, the other put the previous bytes back, and the file was the original.
  `withExclusiveAccess` now takes a process-wide exclusion first, whatever the presenter.
  - *Key*: none, one exclusion for all vaults. A file has several names (symbolic link, `/private`, moved while open), and
    one vault is open at a time. *Cost*: a save stuck in a provider that does not answer keeps every later save waiting,
    another vault's included; opens are not affected. Part 3 gives a way out of that wait (below).
  - *Order*: exclusion, then security scope, then coordination, released in reverse on every path. Nothing takes the
    exclusion inside a coordination, and the presenter answers on its own queue without it: no cycle. The key derivation
    runs before. An access inside an access throws `.access(.failed("nested access"))` instead of hanging. A debug
    assertion keeps it off the main thread.
  - *An open during a save*: `CoordinatedRead` has no presenter, so the exemption does not apply: it waits for the
    coordinator and reads the saved bytes, without the exclusion (tested).
  - *Another process* (the AutoFill extension, later) has another presenter or none: the coordinator makes it wait.
- **`CoordinatedRead`** (#268). `UnlockModel.openFile` reads the vault, and the key file, inside
  `coordinate(readingItemAt:)`, on a Dispatch queue (neither the main actor nor Swift's cooperative pool). Cancelling the
  task calls `NSFileCoordinator.cancel()`: the wait ends at once, nothing is read, the screen is already locked. A
  coordination error → the existing "unreadable" message (key file: its own existing message). The key derivation runs
  after the coordination, so it never keeps another program waiting.
- **Bytes read, not mapped.** `Data(contentsOf:)` replaces `.mappedIfSafe`, at open and in the save. A mapping stays tied
  to the file after the coordination ends, when another program may truncate or overwrite it. Measured on macOS 27, APFS:
  `.mappedIfSafe` does map the file, and the mapped bytes survived a truncation and an overwrite in place; but nothing
  Foundation documents promises it, nor for a provider's volume, and the fingerprint and the decryption must see the same
  bytes. Cost: one copy of the file in memory (293 KB for the 5 000-entry benchmark file), released after the open.
- **Size limit** (#282): above 512 MiB (`DatabaseOpener.maximumFileBytes`) the file is not loaded, at open or in the save:
  one open file is measured and read, never beyond the limit, even if it changes in between. A save that would write more
  is refused right after (b), before it waits for the file: no backup, no write (`VaultWriter.maximumFileBytes`).
  Only an edit changes that answer (#319): until one, the saves that Kadbix starts by itself end the same way without
  writing the vault again; an edit clears the refusal, and Save is advised again.
- **Modification date**: `contentModificationDate`, read after `removeAllCachedResourceValues()` (a `URL` keeps the values
  it read once: the read-back would report the old file's date).
- **`VaultSaveContext`**, recorded at open and kept by `UnlockModel.saving` as long as the database: the fingerprint, the
  `KDBXOpenOptions` of the open and the `CompositeKey` that opened it (with an empty password and a key file, two are
  tried: the one that worked is kept, `DatabaseOpener.openWithKey`). **New in memory**: the composite key now lives while
  the vault is open; it is dropped on lock, on another file and on leaving, never stored nor logged. KDBX 3.1 stays
  refused by the engine (`format.kdbx31_save`).
- **`VaultBackupFolder`**: `Application Support/Kadbix/Backups/<row UUID>/`, `[.atomic, .completeFileProtection]`, the
  folder excluded from device backups, set again before each save; if that fails, no store and so no save. The opt-in is
  not built. A folder goes with its row (#276, decision
  `storage.backups_follow_row`): removing a vault that has backups asks first, then deletes them; a row merged into another
  hands its own over. What is to be done is written in the list (`BackupChore`) and tried again at the next launch when it
  fails, after the saves that wait. A folder without a row is never deleted by itself: the list can be lost or damaged. Nor
  are backups on their way to a row that is lost; removing that row counts and deletes them with its own. A save that ends after
  its row left (`VaultsModel.saveEnded`) has its new backup follow the others. After a created vault took the place of a file
  (#42), the row keeps the backups of the old vault, counted with its own.
- **`VaultPresenter`**: registered while the vault is open and the app is not in the background (`.background` removes it,
  `.active` puts it back, a lock removes it). It has its own queue, follows a move, lets others write, and on a write, a move or a deletion sets
  `UnlockModel.fileChangedElsewhere`, a hint for LOT-042: some providers do not tell presenters (PLATFORM.md
  §4), and what happens during the key derivation or in the background is not heard. The save's content comparison
  decides, whatever the hint says. The save hands the presenter to `CoordinatedVaultFile`, so our own write neither waits
  for it nor tells it.
- **Provider errors** (#218 item 4), in the engine's `VaultStorageError(_:)`, by domain and number:
  `NSFileProviderErrorDomain` (NSFileProviderError.h, https://developer.apple.com/documentation/fileprovider/nsfileprovidererror/code)
  notAuthenticated → `.notPermitted`, insufficientQuota → `.noSpace`, serverUnreachable and
  providerDomainTemporarilyUnavailable → `.unavailable`, noSuchItem, providerNotFound and providerDomainNotFound →
  `.notFound`; `NSURLErrorDomain` (NSURLError.h, https://developer.apple.com/documentation/foundation/urlerror/code)
  timed out, host, connection, DNS and offline → `.unavailable`, authentication and read permission → `.notPermitted`,
  fileDoesNotExist → `.notFound`. The other codes stay `.failed`.

## Behaviour (part 3)
The user saves, and always knows how it ended. Files: `App/Kadbix/Model/UnlockModel+Save.swift`,
`Storage/VaultSaveQueue.swift`, `Storage/SaveControl.swift`, `Library/VaultSession+Saving.swift`,
`Views/SaveMessage.swift`, `Views/UnsavedChangesSection.swift`.

- **One entry.** `VaultSession.save()` finds the row, then `UnlockModel.save(for:)` takes the database, the
  `VaultSaveContext`, the URL and the presenter into a `VaultSaveRequest` and hands it to `VaultSaveQueue`: one serial
  Dispatch queue for saves only (review of #277). It keeps saves in order, where `SaveExclusion` alone would not, and a
  save stuck in a provider takes no thread from the opens. Success sets the new fingerprint and clears
  `hasUnsavedChanges`, never before the read-back.
- **Save button** (`ui.save_button`, #254): "Save" / « Enregistrer », in the vault's toolbar between New Entry and Lock,
  only with unsaved changes, ⌘S on a keyboard. A word and not a symbol: SF Symbols has none for "save", and the nearest
  one (`square.and.arrow.down`) is the one proposed for Import (#252). While saving, a progress indicator named
  "Saving…" takes its place. VoiceOver announces "Changes saved". The "Not Saved" section on top of the list says that
  Save is there, and that Kadbix also tries when the user leaves the app and when the vault locks by itself.
- **During a save** the vault is read, not edited: New Entry, Edit Entry, Edit Group and the editors' Done are off, and
  `apply` and `update` write nothing. Lock is off too, since "discard your changes?" would not be true.

| During a save | Result |
|---|---|
| Second save | not started, `.alreadySaving` |
| Lock (auto-lock, device lock, leaving the vault) | the vault locks at once; the save goes on with what it took, since ending it would drop the edits. What the user then sees: next table |
| Another file chosen | same; the other vault opens without waiting and has its own save, queued behind |
| The same file unlocked again | the open waits for the save, or it would keep the fingerprint of the file being replaced and its next save would be a false conflict. Cancel ends the wait |
| The app goes to the background | a background task of its own; when iOS says that the time is up, a save that has not started to replace is stopped (`.timeUp`), and that is an alert on return: nobody asked for it. A replace that has started goes on |
| "Stop Saving" (shown after 2 s) | `.stopped` at once, even when the provider still holds the thread; nothing is written then or later. Possible until the replace, never during it: `SaveControl` gives the file to whichever of stop and replace comes first |

| The vault locked during the save | On return |
|---|---|
| The save is still running | unlock screen: "Your changes are still being saved." |
| It landed | unlock screen: "Your changes were saved.", until the vault opens or another one is chosen |
| iOS ended the background time first | alert: "Could Not Save", not enough time in the background, nothing was written, the changes are no longer in memory |
| It failed | alert: the reason, and the changes are no longer in memory |
| iOS ended the app itself | said at the next launch: "A save cut short" below |

  An alert shows on any screen. The two lines are on the unlock screen only: from My Vaults, a save that lands says nothing.

- **A symbolic link** is followed: the access is asked for the link that the user chose, the wait and the replace are for the
  real file, and the link stays. The row, its bookmark and its backups stay those of the link. If the app may not write
  beside the real file, the save fails and says so.
- **Moved while open** (#279): before a save, and before an unlock of a file that was open on this screen, the row's
  bookmark is resolved again. When it gives another place, the URL and the presenter follow. After each save the row
  takes a new bookmark, made off the main actor: the save puts a new file in place of the old one. A save that runs is known by
  its row and by each place of its file, so an unlock waits for it even while the new place is still looked up. A file found in a `.Trash` folder was
  deleted: not followed, "no longer where it was". When the bookmark gives nothing in 10 s, the old URL is tried.
  Whatever the place, the content decides (`storage.conflict_rule`): another file is never overwritten.
- **Messages** (`SaveMessage`, EN and FR): the reason with the state of the file, then what becomes of the changes.

| `VaultWriteError` | Said |
|---|---|
| `.access`, `.currentFileUnreadable`, `.replace` | by cause: not found, no space, read-only or refused, no answer, other (with its code); "Nothing was written" |
| `.backup`, `.backupNotVerified` | no backup, so no save; no space is told apart |
| `.serialization` | KDBX 3.1; a cipher or a version that is only read; else "did not pass the check" |
| `.conflict` | nothing overwritten (said first), not the version you opened, no merge yet |
| none: iOS ended the background time | not enough time in the background; "Nothing was written" |
| `.readBack(.unreadable)` | titled "Not Confirmed": not known whether the changes are in the file; previous version in the backups |
| `.readBack(.mismatch(previousIntact: true))` | the file holds the previous version |
| `.readBack(.mismatch(previousIntact: false))` | neither is in the file; previous version in the backups |

  "You can save again" is said only where it can work (`VaultWriteError.canBeRetried`). Not after a conflict, a file not
  found, a refused serialisation, nor the two read-backs that send to the backups: the file may then hold bytes that are not
  the version opened, so the next save is a conflict (#284). There the advice is to copy by hand, in the alert, in the "Not
  Saved" section and in the question before a lock. The Save button stays: the file may come back.
  The two that send to the backups also say that no screen opens them yet and not to delete the app.
- **Conflict.** Nothing is overwritten, the edits stay in memory, Save stays. The merge is LOT-042 (#41). Until then a
  save cannot work again, so the message says to copy by hand what matters before the vault locks. A better way out is
  the owner's choice (#40).
- **KDBX 3.1** (`format.kdbx31_save`) and files the engine does not write: the engine refuses before the key derivation
  and before it reads the file. The "Not Saved" section says it as soon as there is an edit (`UnlockModel.canBeSaved`,
  from the engine's own `outputVersion`). The upgrade to a 4.x copy is #107.
- **A vault that My Vaults could not record** (no bookmark): recorded again at the save, else refused. Its backup would
  be out of reach.

### Leaving the app (#254, `storage.save_on_leaving`)
`VaultSession.saveOnLeaving()`, when the scene enters the background: once for each leaving, never for `inactive` (Control
Center, the app switcher). It is the save of the button, with its own background time, asked for before the turn ends; the
vault stays open. Back in the app, "Not Saved" and Save are gone if it landed; while it still runs, the list says
"Saving…", with "Stop Saving", and the vault is read, not edited.

| When the app leaves | Result |
|---|---|
| Nothing unsaved | nothing |
| A save under way | it goes on; one that was just stopped is followed by a new one |
| The delay or the device locks the vault while it runs | no second save: the vault locks, and the unlock screen says how that save ends |
| It fails, or iOS ends the background time | the changes are still in the open vault. Said once, on return; the same reason is not said again at each return, since "Not Saved" stays on the list with what to do. Said again after a save that landed, for another reason, and always when the vault locks with the changes |
| A conflict, or a file left in doubt | tried again each time; never overwrites. After a doubt that was read, the conflict is not said as another program's change |
| KDBX 3.1, or a file the engine does not write | not tried, no alert: "Not Saved" says all along that the changes stay only until the vault locks. The lock tries, is refused, and says so |
| No row in My Vaults | the save asks for one; when there is none, said once as any failure |
| An editor with changes and no Done | not saved; it is still there on return |

A save on leaving cannot be undone by Lock: "Lock and discard your unsaved changes?" (an alert: the popover of a
confirmation dialog hid "Keep Editing", and made the app crash at the largest text size) drops what came after the last save, and
its message says so. The previous versions are in the backups (no screen yet, #40).

**Background time and a slow key derivation**: the same as for the save of the lock. The derivation runs before the file is
locked, inside the save's background task; when iOS ends the time first, the save is stopped before the replace, nothing
is written, and the changes are still in memory if iOS keeps the app. How long iOS gives is not stated: to measure on a device.

### Locking by itself (#254, `security.autolock_unsaved`)
`VaultSession.lockByItself()`, for the delay and for the device lock. A save starts (`UnlockModel.startSave`), then the
vault locks **in the same turn of the main actor**: "saves first" is the order of the starts, never a wait. The screen,
the open database and the session's key go at once. The save keeps its own copy, key included, until its thread
returns, as any save that outlives a lock. Its background time is asked for before the lock returns, so there is no gap
with the one that waits for the device lock (`BackgroundGrace`).

| When the vault locks by itself | Result |
|---|---|
| Unsaved changes | saved; the unlock screen says "still being saved", then "were saved" (VoiceOver hears it when the app is on screen); a failure is an alert, by the file's name |
| A save under way | it goes on, with every edit: none can be made during a save |
| A save just stopped, by the user or by iOS | a new save takes the edits; only its end is said |
| An earlier save failed, a conflict included | tried again: the file may be back. The protocol never overwrites; the new reason is said |
| The last save left the file in doubt ("Not Confirmed", or neither version in the file) | tried again; a conflict may then be with our own write (#284), so the doubt is said again, with where the previous version is |
| KDBX 3.1, or a file the engine does not write | refused by the engine, the file not read; said with that reason |
| That save does not end (a provider that does not answer) | an unlock waits for it, so "Stop Saving" shows on the unlock screen after 10 s, with what it costs: "If you stop, these changes are lost". Not the 2 s of the open vault, where a stop costs nothing: a slow key derivation must not offer it. 10 s is the time after which My Vaults says that a storage service does not answer (`VaultProbe.timeout`); how long a slow derivation takes on an old device is to be measured. Same rule as in the open vault: possible until the replace, never during it. A stopped save writes nothing, whenever its thread comes back (`SaveControl`), and a later save waits for it (`SaveExclusion`): never two writers. A provider that hangs during the replace itself still keeps the vault closed |
| No row in My Vaults | the row is made after the lock, off the main actor, 10 s at most; without it, no save (its backup would be out of reach), and that is said |
| An editor with changes and no Done | not saved: nothing goes in the vault that the user did not confirm. Said on the unlock screen until the vault opens |

**Lock**, chosen by the user, still asks and never saves by itself.

**When it really fires.** The delay is checked when the app comes back (LOT-023): iOS suspends the app before, and a
suspended app runs nothing. Leaving the app has saved by then, so the lock has something to save only when that save failed or was
stopped: it tries again with the app on screen, behind the lock, with all the time it needs. If iOS closes the app
while it is suspended, only what the save on leaving did not write is lost, and the next launch says so (below).

**The device locks.** What Apple states (read 2026-12-22):
- The notification comes "shortly before protected files are locked down and become inaccessible"
  ([UIKit](https://developer.apple.com/documentation/uikit/uiapplication/protecteddatawillbecomeunavailablenotification)).
- The key of the "complete" class is discarded "shortly after the user locks a device (10 seconds, if the Require
  Password setting is Immediately)" ([Platform Security](https://support.apple.com/guide/security/data-protection-classes-secb010e978a/web)).
- A "complete" file "is accessible only when the device is unlocked"
  ([Encrypting your app's files](https://developer.apple.com/documentation/uikit/encrypting-your-app-s-files)).
- "System conditions may end background execution earlier"
  ([`backgroundTimeRemaining`](https://developer.apple.com/documentation/uikit/uiapplication/backgroundtimeremaining)).

From the code, for a save that is not done in these 10 seconds: the backup is of the "complete" class, so it cannot be written, and the save is refused
before the replace, the file untouched. If the class closes between the replace and the read-back, a vault file of that class cannot be
read: "Not Confirmed", with the previous version in the backups. A vault file of another class is not
affected; which class a provider gives its files is not known. The row's new bookmark may not be stored
(`vaults.json` is "complete"); the next change stores it. **Only a device tells**: the time left after the
notification, the errors iOS gives then, and whether a slow key derivation fits.

### A save cut short (#286)
`SaveJournal`: one file per row in `Application Support/Kadbix/Saves/<row>.json`, with a date and a kind of ending. No
name, no key, no content. The folder is out of the device's backups. The class is "until first user authentication" and not "complete":
the end of a save started by the device lock must still be written, and nothing in it is secret.

| Moment | Record |
|---|---|
| A save starts | `underway`, before anything else of it; after a save that left the file in doubt, that ending: the file may not be whole |
| It fails, or iOS stops it | the kind of failure, or the doubt that is still open about the file, until the alert is closed |
| It lands | none if the open vault shows it; else `saved`, until the unlock screen has shown it or the vault opens |
| The user stops it | none |
| It lands or is stopped, and an earlier failure of the vault was not read | that failure |
| The app leaves the screen with an unfinished editor, or with changes that no save can take (KDBX 3.1) | `unsaved`, until it is back |
| A save on leaving fails for a reason that was already read | that reason, until the app is back |
| The row is removed | none, and the end of a save under way writes none |
| The row is merged into another, or gets its older identifier back (`VaultsModel.merge`) | it follows the row, a save under way included; when both rows have one, both are said |

When the app comes on screen, a record that an earlier process left is said by an alert, by the file's name and with its
date, until it is closed; several vaults one after the other, the latest first. `underway` says that the end is not known, and
that the file should hold the last changes or the version before them (atomic replace), which Kadbix could not check. `saved` is no alert: the unlock screen
of the vault says it. A record that cannot be read, or of a later version, counts as `underway`; records
of rows that are gone are removed. While the list of vaults cannot be read, nothing is said and nothing is removed.
No record stops an open or a save.

**No failure is dropped before it was read** (`UnlockModel.unreadFailures`, `SaveFailureAlert`). The alert is checked on
screen: one asked for while a sheet or another alert comes or goes can be dropped, and SwiftUI does not say so; it is then
asked for again until it shows. It is known by its identity, not by its words (`AlertsOnScreen`), and shows the file's name verbatim:
`Text` would read Markdown in it. Each one waits its turn, whatever other saves
do, and OK reads the one that the alert shows, by its identifier. Only a save of the same edits can settle a failure: it
lands, and the failure is no longer true; or it fails, and the newer reason takes its place, unless the older one is a doubt
about the file, which lasts until a save lands or reads the previous version back. While such a save runs, the failure
waits: the edits may still land. **Limits**: a vault without a row has no record until it gets one; a crash with the app
on screen and no save under way leaves none; a full disk can keep a record from being written.

**Left for later**: the list of backups with "Restore as a new vault" and "Delete".

## Intended differences
- **Conflict by content, not by date.** ADR 0004 says "compare the file's version/modification date"; PLATFORM.md §4
  says "compare hash/modificationDate". Part 1 compares size and SHA-256 and records the date without deciding on it:
  a date-only change cannot lose data, and a content change with an unchanged date (coarse provider dates) must not
  be missed. Decided by the owner: `storage.conflict_rule`.
- **Read-back compares bytes, not a second decryption.** The bytes were decrypted and parsed in (b); equality of the
  landed bytes with them proves the file decrypts too, without a second KDF.

- **`.forMerging`, not `.forReplacing`.** This spec and PLATFORM.md §4 asked for `.forReplacing` until 2026-12-22: a
  technical error, not a decision. NSFileCoordinator.h (iOS 27 SDK) says of it: "Don't use this when simply updating the
  contents of a file, even if the way you do that is writing the contents to another file and renaming it into place."
  Seen in the tests: with it, a program that has the file open is told of a deletion and not asked to save.
  The header also says that a `.forReplacing` writer is not handed the new URL of a file renamed while it waits; on the
  iOS 27.3 simulator it was, with both options. The rename test therefore holds the behaviour, not the choice.
- **The key file is read under coordination too**, beyond #268: ADR 0004 says every read.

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
Part 2 (app tests, real files, coordinators and presenters on a temporary folder): `CoordinatedVaultFileTests` (read,
replace, read back with the new date; atomic for a program holding the old file open; others wait, and it waits for
others; other programs save first and are told of no deletion; a rename while waiting is followed; balanced scope; coordination refused; read-only folder; permissions kept; missing file; nothing outside the access; not mapped),
`SaveExclusionTests` (a second access waits with the same, another or no presenter and under another name; shared by the
app; nested; an open waits for a save), `CoordinatedReadTests` (waits, off the main thread; cancelled while waiting and before; refused), `VaultPresenterTests`
(lifecycle, hears others, own write silent while its queue is stopped, follows a move), `VaultBackupFolderTests`,
`VaultOpenTests` and `VaultSaveTests` (the open waits, fails and stops as #268 asks; the save context and when it is dropped; open, edit, save
twice, reopen; conflict, also with changes another program saves at that moment; two saves at once; moved while open; late notice dropped; presenting through lock and background), `VaultBackupTests` (provider and network errors, engine).
Part 3: `SaveFlowTests` and `SaveFlowEdgeTests` (real files, the app's own opener and queue: open, edit, save, lock, reopen, save again; nothing to
save; conflict; KDBX 3.1; moved twice with a save between; moved then unlocked; another file at the old place; in the
trash; through a symbolic link; the background time ends before or after the lock; the VoiceOver announcement; stopped while
another program holds the file, then saved), `SaveStateTests` and `SaveLockTests` (the write is played: exclusion, the request,
each failure, lock and what is said after it, reopen, also while a moved file is looked up, another file, background, what can be
saved, stop against replace, stop frees the thread), `SaveMessageTests` (every
case in both languages, what each says of the file, no stale text), `DesignSystemTests.vaultSaveButton` and
`whileSaving` (source scans: Lock and Stop off, ⌘S), `CoordinatedVaultFileTests.throughLink`.
Locking by itself and the record: `AutoLockSaveTests` (the write played, then real files: each row of the table, both
triggers, the lock before the end, the background time without a gap, the announcement), `SaveJournalTests` (the file:
content, exclusion, damaged or later versions, sweep, same words later), `LeavingSaveTests` and `LeavingSaveEdgeTests` (each row of the table of leaving),
`UnreadFailureTests` (no failure dropped, whatever other saves do; the alert), `LockSaveEdgeTests` (doubt, stop from the unlock
screen, a row that changes identifier), `SaveLaunchTests` (a launch is a new session on the
same folders: each row of the record's table, two vaults, unreadable list, the app's wiring), `UnfinishedEditTests` (an editor left open).
Screenshots: `docs/assets/screenshots/autolock-save/`, from a UI test that leaves the app, closes it and starts it again.
By hand (#254, on a device): lock the phone during a save and just after an edit; a slow key derivation; an offline file.
By hand (parts 2 and 3, LOT-032): coordinated replace on each provider, disk full on device.

## Pending
- **After "Not Confirmed"**, a second save compares with the version that was opened: if the new bytes did land, it is a
  conflict with our own save. Nothing is lost, and the message no longer advises to save again; the cause is #284.
- **A vault already in the trash when it is opened** from My Vaults is saved there: #283.
- **A way to keep the edits after a conflict** before the merge exists: decision needed on #40.
- **Tags and creation date lost on save**: #280.
- **Backups and key changes** (lesson K7): a master-key change must re-encrypt or delete the backups made with the old
  key. Not in part 1 (the pipeline saves with the key it is given); needs an issue for the key-change lot.
- Settled 2026-12-15 (docs/DECISIONS.md): conflict rule, backup retention, backups in the engine (ARCHITECTURE.md
  amended); backup naming is the store's own (`DirectoryBackupStore`).
- **New vault** (LOT-043): no previous file, so no conflict check and no backup; not handled by `VaultWriter` yet.

## Lessons
To carry at closing: the read-back after a replace must compare bytes and handle "success but nothing written"
(PLATFORM.md §4); a structural census catches a writer that drops content the byte-level read-back cannot see.
