# LOT-016: Merge engine

- **Module / layer:** engine (`Packages/KDBXKit/Sources/KDBXKit/Merge/`); no UI
- **Model:** Claude Opus 5.6 (kadbix.cloud.lot.016) → reviewer: Fable 5.2
- **Difficulty:** hard
- **Issue:** #25  ·  **Depends on:** LOT-014 (#23, merged). The screen is LOT-042 (#41)

## Summary
A vault is open with unsaved edits, and another device changed its file. The engine compares the two versions, says what
differs and what the user has to decide, before anything changes, then builds one vault. No edit disappears without a trace or
a question.

## Interface
`Database.mergePlan(with:base:)` → `MergePlan` (`changes`, `conflicts`, both versions of each object) →
`MergePlan.merged(choices:recycleBinName:now:)` → `MergeResult` (`database`, `summary`). For the app (#41):

1. Open the file that changed (`VaultWriteError.conflict`), with the key of the open vault. If that key does not work, the key was
   changed there: ask for it. Keep the fingerprint of the bytes read.
2. `mine.mergePlan(with: theirs, base: opened)`: `opened` is the vault as it was opened, or as last saved. Keep that value in
   memory: a copy costs nothing until one of the two changes.
3. Show `changes` and `conflicts`, or merge at once when the vault is set to "always merge automatically".
4. Save `result.database` with `VaultWriter`, `expected` being the fingerprint of step 1, always with the key
   that opens the file now, never one chosen by the dates of the versions ([LOT-042](LOT-042-merge-screen.md)).
   If the file changed again, start over with `mine` = the merged vault and **`base` = the `theirs` just merged**: what the user has decided is then not asked again.

The open vault is unchanged until the app takes the result.

## Sources
- https://keepass.info/help/v2/sync.html, "Technical Details" (read 2026-12-26): last modification time decides; "performed on
  entry level"; "in case of parallel updates and collisions, KeePass tries to store all information in an appropriate place", the
  older version as a history entry; "history entries are merged, without performing deletions", then the automatic maintenance.
- https://keepass.info/help/base/multiuser.html: "KeePass uses the latest version of the entry based on the last modification time".
- https://keepass.info/help/download/KDBX_XML.xsd: `TDeletedObjects`, `TTimes/LocationChanged` ("used by the synchronization
  algorithm to determine the latest location"), `Meta/SettingsChanged` and the other change times.
- KeePass 2.62 on Mono, black box: `Fixtures/keepass-2.62-merge/`. The rules the pages do not give: KDBX-NOTES G35 to G39.

## Behaviour
"Suggested" is what the merge does without a choice.

| Case | Result | Question |
|---|---|---|
| Same content on both sides | the later one; the latest access time and the highest usage count | no |
| Entry or group changed on one side | that version | no |
| Entry changed on both sides | suggested: the latest, the open vault at the same time. The other goes to the history | yes |
| Group or setting changed on both sides | same; the other version is only in the plan: there is no history for them | yes |
| Moved on one side, edited on the other | both | no |
| Moved to two places | suggested: the latest move | yes |
| Deleted on one side, untouched on the other | deleted | no |
| Deleted on one side, edited or moved on the other | suggested: kept, dated after the deletion. Deletion chosen: to the bin when it is on | yes |
| Deleted for good on one side, in the bin on the other | stays in the bin | no |
| Absent on one side without a `DeletedObject` | kept | no |
| Put in the bin on one side, edited on the other (for a group: something in it) | suggested: out of the bin | yes |
| Group deleted, something in it survives | the group stays, with what survives | no |
| Group renamed or moved on one side, deleted on the other | suggested: kept with all it held | yes |
| Two groups moved into each other | the latest move holds, the other is undone | yes |
| Histories | all versions, by time, each once, then the vault's limits; the version that lost a conflict is over the limits, until the next edit of the entry or the next merge on another device applies them (G37) | no |
| A bin made on each side | the latest is the bin and holds the other | no |
| Name, description, default user name, bin, templates group, general settings, cipher and KDF, each custom data item, each icon | each on its own, by its change time | when both changed it |
| Attachments, icons, tags, custom data | come with the version taken, in the history too | no |
| Unknown XML (plugin data), on any object, history versions and deletion rows included | both sides' (`MergeUnknown.swift`, G35): what an app dropped comes back, what one side changed or removed since `base` is followed; an attribute both changed has the value of the version taken; a namespace declaration is never removed; one prefix with two addresses is two namespaces, and each element and attribute keeps its own (G42) | no |
| Deleted on both sides, or a deletion chosen | the latest date; never an earlier one | no |
| Repeated UUIDs | paired in document order, per kind; nothing dropped, but merging again may date a repeated bin again | as above |

**Which side changed?** In this order: the history (a version found in the other's history is the older one, whatever the clocks
say), `PreviousParentGroup` for a move, then `base`. Only when these do not tell do the times suggest, and the user decides.
Without `base`, more is asked. A change found on their side counts without a question only when it is dated later than what it
replaces, and an object deleted before `base` comes back without a question only when it is dated after that deletion: a storage
service can bring an older copy back.

**Dates.** A version that replaces a later one, a move that replaces a later one and an object kept against a later deletion are
dated by the merge, so that KeePass, which only looks at the times, keeps them too.

**A choice that cannot be followed.** A group chosen for deletion stays while something in it is kept; of two chosen moves that put
groups inside each other, the earlier is undone. `summary.resolved` then names the side that holds, not the one chosen.

**Errors.** `differentDatabase` (other root UUID), `unrelatedBase`, `unknownConflict`. Nothing else fails.

**Key and KDF.** The engine gets two decrypted vaults and never sees a key, nor says which one to save with: always the
file's (step 4). The result has the later `MasterKeyChanged`, which is a date and chooses nothing. The KDF and the cipher are
the `encryption` setting. A cipher Kadbix cannot write never replaces one it can. The higher format version is
kept.

## Intended differences: KeePass 2.62
30 pairs merged by both (`MergeKeePassTests`): the same result for 18; for the others:

| Pair | KeePass 2.62 | Why not here |
|---|---|---|
| Edited on both sides in the same second | takes the other file's version; this one is gone, not even in the history | an edit lost in silence |
| Edited, then deleted later on the other side (also in a deleted group) | deleted with the edit | same |
| Moved, and deleted on the other side, even before the move | deleted | same |
| Group renamed, then deleted on the other side | deleted | same |
| Two history versions of the same second | keeps this side's | a version lost |
| Version that lost the conflict, history full | may be trimmed at once | it would leave no trace |
| Edited on one side, put in the bin on the other | in the bin, with the edit | the edit goes out of sight |
| A bin on each side | one of them becomes an ordinary group | deleted entries come back |
| Two groups moved into each other | keeps the open vault's move when it is the earlier one too | the result depends on the device |
| Move undone, or chosen at the same time | same place, not dated | a third device would move it again |

Also seen, not compared pair by pair: with KeePass the history limits and the maintenance days are never taken from the other file,
custom data items of the vault keep this side's value when dated within the same second, and another root UUID is merged in as a group.

## Rules told to the user
The page "Merge Rules" (Settings, and the merge screen; #387) says these in plain words, in every language of the app
(`App/Kadbix/Model/MergeRule.swift`). A change that breaks a test below changes a rule: change its text too. `MergeRuleTests` checks
that every rule is here and that its tests exist.

| Rule | Proved by |
|---|---|
| `intro` | the app, the loss at a lock: `MergeShowingTests.locks`, `AutomaticMergeTests.onLock` |
| `oneVersion` | `MergeEntryTests.editedOnOneSide`, `MergeGroupTests.groupRenamed`, `MergeDeletionTests.deletedUntouched`; asked: `MergeGroupTests.olderCopy`, `MergeDeletionTests.deletedBeforeBase` |
| `bothVersions` | `MergeEntryTests.editedOnBoth`, `MergeGroupTests.groupRenamedOnBoth` |
| `fullHistory` | `MergeHistoryTests.historyLimits`, `MergeHistoryTests.loserGoesWithTheNextEdit`, `MergeHistoryTests.loserGoesOnTheOtherDevice` |
| `noHistory` | `MergeGroupTests.groupRenamedOnBoth`, `MergeSettingTests.ownTimes`; the backup is the file as it was, without the open vault's version: `MergeFileTests.endToEnd`; what the merge screen shows: `MergeFileTests.settings`, `MergeFileTests.iconNamedOnly` |
| `deleted` | `MergeDeletionTests.editedAndDeleted`, `MergeDeletionTests.movedAndDeleted`, `MergeDeletionTests.chosenDeletionWithoutBin`, `MergeGroupTests.chosenGroupDeletionHeldBack` |
| `recycled` | `MergePlaceTests.editedAndRecycled`, `MergePlaceTests.groupRecycledWithEdits` |
| `twoBins` | `MergePlaceTests.twoBins` |
| `removedHistory` | `MergeHistoryTests.historyOnly`, `MergeHistoryTests.historyLimits` |
| `newKey` | the app: `MergeFlowTests.newKey`, `MergeKeyTests.newKeyWhateverTheDates`, `MergeFileTests.newPassword` |
| `automatic` | the app: `AutomaticMergeTests.offByDefault`, `AutomaticMergeTests.alone`, `AutomaticMergeTests.asks` |

## Data and compatibility
None: no new field. The result is an ordinary KDBX vault, of the higher of the two versions.

## Tests
- `MergeEntryTests`, `MergeDeletionTests`, `MergeGroupTests`, `MergeHistoryTests`, `MergePlaceTests`, `MergeSettingTests`: each row above.
- `MergeUnknownTests`: a vault with unknown XML on every object of the model, saved or edited by an app that keeps none; the
  three-way rule case by case; both sides' additions; the result saves.
- `NamespaceTests` (#390): the saved XML, resolved by code of the test, says the same after a move, an import or a merge.
- `MergeCopiesTests`: 20 000 deletion rows with one UUID and 20 000 copies of one history version on each side.
- `MergePropertyTests`: 404 random pairs, with clocks that do not agree. No version lost; same input, same output; merging
  again changes nothing and asks nothing; both directions agree when the clocks do; each version keeps its own attachments; the result saves
  and reads back. Repeated UUIDs, extreme and absent times, dangling references, 4 096 levels on a 512 KiB stack.
- `MergeKeePassTests`: against KeePass's results, kept in `expected.json`; `merge.sh` makes them again.
- `MergeBenchmark`: docs/PERFORMANCE.md.

## Pending
- Unknown header fields and public custom data that another app dropped: part of the `encryption` setting, so gone when that side is
  taken; without `base`, a question (#389).
- Product choices no decision covers, for the owner: listed in the PR.
- KeePass's own window (`File > Synchronize`) and .NET on Windows were not run; nor KeePassXC's merge.
- `ImportUUIDPolicy.merge` is still refused: merging inside an import is another feature.

## Lessons
- Two files alone cannot tell a deletion from an edit that was deleted elsewhere: the last common version does, and the app has it.
- "Merging twice changes nothing" on random vaults found what no single case showed: history limits that dropped the version kept
  by the first merge, and a group dated again at each merge.
- "Unknown XML is kept" was tested on four objects and missed on nine. One test now visits every object of the model, and fails
  if one is left out.
- Merging copies one by one looks harmless and costs the square of their number: a file decides how many there are.
