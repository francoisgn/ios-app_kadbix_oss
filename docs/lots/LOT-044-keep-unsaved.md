# LOT-044: Keep the unsaved changes of a vault that locks during a conflict

- **Module / layer:** engine (`Storage/`), app (save, lock, unlock, texts)
- **Model:** Claude Opus 5.6 (kadbix.cloud.lot.398) → reviewer: another model, strongest tier
- **Difficulty:** hard (data loss and a secret on disk)
- **Issue:** #398  ·  **Depends on:** LOT-041 (#40), LOT-042 (#41), both merged
- **State:** the engine part is built (PR 1) and nothing uses it yet; the rest is a plan. "Today" is `develop` at 5b31dc5

## Summary
My vault has unsaved changes, its file was changed elsewhere, and the vault locks. Today the changes are lost. Kadbix will keep them,
encrypted, and the next unlock brings back the vault with its changes and the merge screen. Owner: option A, before 1.0 (`release.vault_copies`).

## Sources
Paths are under `App/Kadbix/` or `Packages/KDBXKit/Sources/KDBXKit/`.
- The lock starts a save, then drops the vault in the same turn: `Library/VaultSession+Saving.swift:50-54`, `Model/UnlockModel.swift:283-284`.
- That save has encrypted and verified the new file **before** it meets the conflict: `Storage/VaultWriter.swift:39`, then `:63`. Those
  bytes are then thrown away. Each save draws a new salt (`Database/KDBXSave.swift:136-140`), so encrypting again would derive the key again.
- A merge needs the last common version (`base`), which is in memory only: `Model/OpenedVault.swift:23`. Without it, more is asked
  (LOT-016, "Behaviour").
- With the merge screen up, leaving the app starts no save: `Library/VaultSession+Saving.swift:69-73`. The delay locks only when the app
  comes back; if iOS closes the app before that, no lock ever runs (LOT-041, "When it really fires").
- Backups: one folder per row, class "complete", out of the device's backups: `Storage/VaultBackupFolder.swift:19,24`.
- iPad windows: `WindowGroup` with a generated scene manifest (`KadbixApp.swift:8`, `App/Kadbix.xcodeproj/project.pbxproj:431`).
  Each window has its own session (`Views/RootView.swift:18`).
- Apple, read 2027-01-01: a file of the class
  [`completeUnlessOpen`](https://developer.apple.com/documentation/foundation/fileprotectiontype/completeunlessopen) "can be created while
  the device is locked, but once closed, cannot be opened again until the device is unlocked". The "complete" class closes about 10 s after the
  device locks (LOT-041, "The device locks").

## Behaviour

### What is kept
| | |
|---|---|
| What | two KDBX files: **the vault with its changes** (the bytes the save had ready) and **its base** (the file's bytes as last read or saved) |
| Where | `Application Support/Kadbix/Copies/<row>/<open>/<copy>/changes/` and `…/base/`. All three are UUIDs, `<open>` drawn at each unlock: no path says the vault's name or its file. The pair has a folder of its own, so that changes never lie beside another base: in a merge, a wrong base passes for deletions |
| Writer | an engine type, `KeptChangesStore`, over `DirectoryBackupStore` (unique names, atomic, tested on Linux). One instance for the app: its calls wait for each other. Called on the save's own queue, before the conflict is reported |
| Key | the vault's own, as it was open. No new key, nothing in the Keychain. Never in the clear: the store takes the changes as `NewVaultFile`, which only an encryption makes; the base is the file's own bytes, and is not written if its outer header does not parse. The store has no default protection: the app must name it |
| File protection | `completeUnlessOpen`: a lock by the device can still write it |
| iCloud or computer backup | excluded, as the vault's backups are. A lost or replaced device loses them |
| Cost | disk: twice the file (293 KB each for 5 000 entries), up to four times while one is replaced. Memory: the file's bytes stay while the vault is open, until #397 has them on disk |

### When it is written
**At every conflict that a save meets**, not only at a lock: the bytes are ready, and this is the only way to survive iOS closing the app behind
the merge screen. The lock's own save then replaces the copy if it meets the conflict again. No key derivation is added. The file must still be read to find a
conflict; if it was known before the lock, the copy is already there, even if iOS gives no time.
- Base first, then the changes. The same base is not written twice. A replacement is written and read back before the older one goes. If the device is locked it cannot be read back:
  both stay, and the newest that opens is used.
- "Always Merge Automatically": the copy is written first, then the merge is tried. It is of the open vault, never of a merge: choices made on
  the merge screen are asked again.
- **Prepared bytes are never written after a further edit.** They are a local value of one run of `VaultSaveQueue.write` (prepare, write, keep):
  never returned, never in the model. A retry, `AutomaticMerge` included, is a new request with its own `prepare`. The vault cannot be edited
  while that run lasts (`isSaving`). A kept copy is only ever opened as a vault, never written over the file as it is.

### At the next unlock
1. The unlock waits for a save still running, as today (`Model/UnlockModel+Save.swift:298`).
2. The typed key opens **the copy first**. The vault is then as it was before the lock: changes, "Not Saved", base.
3. The merge screen opens. It reads the file, asks for its key if it is another one (`Model/MergeFlow.swift:122`), and goes on as today. With
   "Always Merge Automatically", a save is started instead. Cost: one derivation for the unlock, as today, then two in the merge (file, base).
4. Face ID and the remembered key file are neither offered nor changed by such an unlock: the key may be the old one.
5. The copy does not open with that key: the file is opened as today, and a section on top of the vault offers the changes (below). A
   mistyped key therefore costs two derivations while a copy waits.

### When it is deleted
| Path | Copy |
|---|---|
| A save or a merge of these changes lands, read back | deleted at once, on the same queue |
| "Discard Changes and Lock", or "Discard Changes" in the new section | deleted |
| Vault removed from the list | deleted, after a question: this is the user's word. The store first renames the folder, in one step, before the row leaves the list: cut short after that, the next launch finishes it. If the rename fails, the row stays and it is said. A save that ends after the removal removes what it kept. Today "Remove" asks nothing (`Views/MyVaultsView.swift:123`) |
| A new vault replaces the file (#376) | deleted with what `fileReplaced` already drops (`Library/VaultsModel.swift:199`) |
| Key changed elsewhere | kept until merged or discarded (choice 1) |
| Row merged into another | moved with it, never deleted (below) |
| A base alone, or a removal cut short | swept at launch. The sweep never removes changes, whatever the list says |
| Changes of a row that is not in the list, and was not moved | kept, and offered in My Vaults until the user chooses its file or discards them |
| App deleted | goes with the app's container |
| Cancel on the merge screen, time passing | **kept**: unsaved changes never expire |

### A row that becomes another one
Today the record of a save follows in memory and on disk, before the list is saved (`Library/VaultsModel.swift:96-104`, `Storage/SaveJournal.swift:89`).
A copy needs more: a move cut short would leave changes under a row that no longer exists. So:
1. The row that stays notes the identifier of the one that goes, in `vaults.json`: one write holds both, so neither is known without the other.
2. Then the store moves the copies, off the main actor. A save that ends later under the old identifier moves its copy again.
3. At launch, once the list could be read: every noted move is made again (`move` can be repeated), then the noted identifiers whose move worked are
   forgotten, then the sweep runs. If the list could not be written, the old row is still in it and nothing is lost.
4. What `rows()` still gives and the list does not know is an orphan: the list was damaged, or the app was closed between a removal and the end of a
   save. It is offered, never deleted alone. So a copy of a removed vault goes with the removal, and an orphan goes when the user says so.

### What the user reads
| Where | English | French |
|---|---|---|
| Unlock screen | Your unsaved changes were kept on this device. Unlock to merge them with the file. | Vos modifications non enregistrées ont été gardées sur cet appareil. Déverrouillez pour les fusionner avec le fichier. |
| "Not Saved", conflict met (`SaveMessage.mergeBeforeLock`) | The file was changed by another app or device. Tap Save to compare the two versions and merge them. If this vault locks first, Kadbix keeps your changes, encrypted, until the next unlock. | Le fichier a été modifié par une autre app ou un autre appareil. Touchez Enregistrer pour comparer les deux versions et les fusionner. Si ce coffre se verrouille avant, Kadbix garde vos modifications, chiffrées, jusqu’au prochain déverrouillage. |
| Merge screen, last sentence of `MergeMessage.intro` | If the vault locks before that, your changes are kept, encrypted, until the next unlock. | Si le coffre se verrouille avant, vos modifications sont gardées, chiffrées, jusqu’au prochain déverrouillage. |
| Same, `changedAgain` | If the vault locks before you save the merge, your changes are kept, but you will have to choose again. | Si le coffre se verrouille avant l’enregistrement de la fusion, vos modifications sont gardées, mais vous devrez refaire vos choix. |
| Merge Rules, second sentence of `MergeRule.intro` (#410) | If the vault locks while the merge waits for you, Kadbix keeps your unsaved changes, encrypted on this device, and offers the merge at the next unlock. | Si le coffre se verrouille pendant que la fusion vous attend, Kadbix garde vos modifications non enregistrées, chiffrées sur cet appareil, et propose la fusion au prochain déverrouillage. |
| They could not be kept: "Not Saved", merge screen | today's sentences, which say that a lock loses them | idem |
| They could not be kept: alert after the lock, added | They could not be kept on this device either. | Elles n’ont pas pu être gardées sur cet appareil non plus. |
| Section, other key: title | Changes to Merge | Modifications à fusionner |
| its text | Changes of %@ are kept on this device, under the password or key file this vault had then. | Des modifications du %@ sont gardées sur cet appareil, avec le mot de passe ou le fichier clé que ce coffre avait alors. |
| its buttons | Merge… / Discard Changes | Fusionner… / Abandonner les modifications |
| Section, damaged copy | Changes of %@ were kept on this device, but the copy is damaged and cannot be opened. | Des modifications du %@ ont été gardées sur cet appareil, mais la copie est endommagée et ne s’ouvre pas. |
| My Vaults, changes of a vault that is not in the list | Changes of %@ belong to a vault that is no longer in the list. Buttons: Choose Its File… / Discard Changes | Des modifications du %@ appartiennent à un coffre qui n’est plus dans la liste. Boutons : Choisir son fichier… / Abandonner les modifications |
| "Stop Saving" when locked, a copy is there | If you stop, your changes stay on this device until the next unlock. | Si vous arrêtez, vos modifications restent sur cet appareil jusqu’au prochain déverrouillage. |
| Removing the vault | Remove “%@” and its changes to merge? The changes kept on this device are deleted. The file is not touched. | Retirer « %@ » et ses modifications à fusionner ? Les modifications gardées sur cet appareil sont supprimées. Le fichier n’est pas touché. |

"Discard Changes" asks first. Whether a lock whose changes were kept also shows an alert is choice 5.

### When something fails
| Case | What happens |
|---|---|
| No space for the changes | not kept; the alert after the lock says the loss, as today. An older copy of the same changes stays |
| No space for the base only, or a base that reads back wrong | the changes are kept without it; the merge asks more questions |
| A link in the place of one of the store's folders, its own included | refused at each level, not followed. It takes write access to the app's container |
| Power lost just after a replacement | not known: whether the new copy is on the disk before the older one goes depends on iOS |
| App killed while writing | each file is whole or absent; the older copy is still there. Without changes, the folder is swept |
| App killed between the save and the deletion | the copy comes back once: the merge can ask again what was settled, nothing is lost |
| App killed, or no time left, with edits made after the last copy | the copy comes back, and the record of LOT-041 says that the last changes were not saved |
| The copy does not open | a wrong key and an altered file cannot be told apart (`DatabaseOpenError.wrongPassword`): the section offers its key again. Damaged: said. Never deleted by itself |
| The copy is older than the file | the normal case: three versions are compared, no date decides which file wins |
| The file went back to the version opened | nothing to ask: "Merge and Save" writes the changes |
| The file is out of reach, damaged or another vault | once unlocked, the vault shows its changes and the merge screen says why it cannot go on. A row already known as out of reach still asks to locate the file first (#397) |
| Two conflicts in a row (the file changes again, or a second lock) | same `<open>` folder: one copy, replaced. If the base is another one (a save landed between the two), the new pair is written whole before the older one goes |
| Two windows on iPad | one folder per open, so neither overwrites the other. A copy whose vault is still open, or still being saved, in a window is not offered to the other one. Two that wait: the oldest first, the other at the next unlock |
| Password changed elsewhere, **old** one typed | the copy opens; the merge screen asks for the file's key, as today |
| Password changed elsewhere, **new** one typed | the file opens; the section's "Merge…" asks for the earlier key, then the merge starts with the file already open and keeps its key. Off while the vault has other unsaved changes |
| The vault has no row, and gets none | nothing can be kept, as no save is possible today; said |

## What #397 reuses
The folder `Copies/<row>/`, its protection, exclusion, sweep and the paths above that delete it. Its last-known-good copy is the same thing as the `base`
here: once it is written at each open and save, the bytes held in memory go. Not built here: that writing, opening without the file, any setting of #95.

## Data and compatibility
New files, each a plain KDBX 4 file, which an older version of the app ignores. `vaults.json` (PR 2): `formerIDs` on a row, optional, empty when absent; an older
version drops it, and the changes of an unfinished move are then offered as an orphan's. The save records do not change.

## Tests
Engine, on Linux, each seen red with a deliberate break of the code. `KeptChangesStoreTests`: `keepsBoth`, `replacesAfterReadingBack`, `otherBase`,
`olderStaysWhenWriteFails`, `unreadableNowKeepsBoth`, `clockSetBack`, `withoutBase`, `unlistableOlder`, `unreadableBase`, `twoOpens`,
`halfWrittenIsSwept`, `orphanStays`, `unlistableIsNotSwept`, `linksRefused`, `followsItsRow`, `removedWithItsRow`, `noClearText` (known secrets
searched in every file, and every path). `KeptChangesConcurrencyTests.whileKeeping`: each call against a running `keep`. `VaultWriterTests`:
`conflictGivesTheVerifiedBytes`, `conflictBytesDropped`, `oneDerivationPerSave`, `prepareRefuses`.

App, on the macOS CI, written first:
- `KeptChangesLockTests`: `keptAtALock` (delay, device, idle), `keptBeforeALock`, `noSpaceIsSaid`, `mergeKeepsTheOpenVault`, `editAfterAConflict` (what is kept or saved next has the last edit), `protectionAndExclusion`, `nothingKeptWithoutAConflict`.
- `KeptChangesUnlockTests`: `mergeScreenHasTheEdits`, `afterARelaunch` (new session, real files), `oldPassword`, `newPassword`, `biometricsUntouched`, `automaticMerge`, `damagedCopy`, `fileOutOfReach`, `twoWindows`.
- `KeptChangesEndTests`: one per row of "When it is deleted", `cancelKeepsIt`, `moveCutShort` at each step, `damagedListLosesNothing`, `removalDuringASave`.
- Tests that prove today's loss and change: `AutoLockSaveTests.realConflict`, `MergeShowingTests.locks`, `AutomaticMergeTests.onLock`,
  `MergeGuardTests.warnsBeforeALock`; the `intro` row of LOT-016, "Rules told to the user", names two of them.

**Only a Mac**: the app builds; the screens (iPhone, iPad, light, dark, largest text, VoiceOver). **Only a device**: an atomic write of this class after the device has
locked; the time iOS leaves after the notification; that the class is really applied (a simulator does not prove it).

## Order of the work
Two PRs: the first changes nothing for the user and is reviewed for what reaches the disk; the second has the behaviour and its texts together.

| PR | Step | Size (code + tests, lines) |
|---|---|---|
| 1 (`Refs #398`) | `VaultWriter`: prepare, then write; the bytes are available after a conflict | S, 25 + 105 |
| 1 | `KeptChangesStore` | M, 295 + 485 |
| 2 (`Closes #398`) | The base's bytes beside `base`; keep at a conflict, delete once landed | M, 150 + 200 |
| 2 | Unlock from the copy, then the merge; Face ID and key file left alone | M, 150 + 250 |
| 2 | The section for another key, and its way into `MergeFlow` | M, 150 + 150 |
| 2 | Removal, replacement, row moves and their replay, orphans, sweep, windows | M, 150 + 250 |
| 2 | Texts (EN, FR), `MergeRule`, LOT-016, LOT-041, LOT-042, ARCHITECTURE, README, the note on `security.autolock_unsaved` in DECISIONS | S, 80 + 60 |
| after | Mac and device checks (`needs: host`) | S |

## Pending
Choices of the owner, `status: needs-decision`. PR 1 waits for none of them.

| # | Question | Recommended | Alternative |
|---|---|---|---|
| 1 | The password was changed elsewhere. The kept changes, a whole vault, still open with the **old** one (lesson K7: a copy should not outlive its key) | keep them until merged or discarded, and say so | delete them once the file opens with the new key, and say that they are lost |
| 2 | Say in My Vaults that changes wait | yes, one line on the row: "Changes to Merge" / « Modifications à fusionner » | on the unlock screen only |
| 3 | The lock's save fails for another reason (service that does not answer, no time) | keep them too, with #397, which opens a vault without its file | in this lot, or never |
| 4 | "Lock" tapped by the user during a conflict | as today: "Discard Changes and Lock" or keep editing | a third button, "Keep Changes and Lock" |
| 5 | The vault locked by itself and its changes were kept: still an alert? `security.autolock_unsaved` asks that the next unlock says that the changes could not be saved, and why | no alert: nothing is lost, and the unlock screen says it | the alert stays, with other words: the file was not written, the changes are kept |

## Lessons
None yet.
