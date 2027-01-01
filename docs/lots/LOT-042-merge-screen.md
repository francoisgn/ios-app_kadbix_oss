# LOT-042: Merge screen

- **Module / layer:** app (`App/Kadbix`), one file of the engine (`Merge/MergeDifferences.swift`)
- **Model:** Claude Opus 5.6 (kadbix.cloud.lot.042) → reviewer: Fable 5.2
- **Difficulty:** hard
- **Issue:** #41  ·  **Depends on:** LOT-041 (#40), LOT-016 (#25), both merged; released with #390 only (owner, 2026-12-29)

## Summary
A vault is open with unsaved changes, and another app or device changed its file. The save finds it, and one screen shows what
differs and the conflicts; the user chooses the version to keep, then the merged vault is saved. Per vault, a merge without a
conflict can be made automatically.

## Sources
- Owner's decisions on #41: 2026-12-06 (automatic merge per vault, off by default, short summary), 2026-12-23 (handled like an
  import; one clear screen of differences and conflicts; the user chooses the source of truth), 2026-12-29 (the merged vault becomes
  the open one only after its save). The seven merge rules: table of #377, accepted on #25.
- What a merge decides: [LOT-016](LOT-016-merge-engine.md). The app decides nothing of it.

## Behaviour

```
Save → conflict → read the file again → same key? ── no ──→ ask for its key ─┐
                                          │ yes ←────────────────────────────┘
                                          ▼
               compare (base: the vault as opened or last saved) → the screen → "Merge and Save"
                                          ▲                                          │
                                          └── file changed again (mine = merged) ────┤
                                                                                     ▼
                                                saved and read back → the merged vault is the open one
```

| Case | What happens |
|---|---|
| Save, the file changed | the merge opens at once; no alert |
| The save made on leaving the app meets it | the merge is on screen on return; it reads the file only then |
| Something is being edited, imported or asked | the alert says to finish, then to tap Save |
| Conflict | the side the engine suggests is chosen and marked "Suggested"; the user can choose the other. Each side: what choosing it does, its date, the values that differ, long ones from their first difference |
| Password, protected field, one-time-password seed | named, never shown, on both sides even if one side does not protect it |
| The merged vault is refused, or its save fails | the open vault with its changes stays, with its own `base`; the screen says why; Try Again keeps the choices |
| The file changed again before the merge landed | compared again from the merge just made; what was decided is not asked again. Cancel still goes back to the vault as it was |
| Cancel | the changes stay, not saved; Save opens the merge again |
| The vault locks | the screen goes. A merge being saved goes on; else the lock's own save tries, and a loss is said at the unlock (`security.autolock_unsaved`) |
| The file has another key | its password and key file are asked for. The merge is saved with that key, whatever the dates of the two versions say: a password changed elsewhere never comes back in silence. (Kadbix cannot change a key itself. Once it can, `MergeFlow.contextToSave` has to know of that change; the plan's `keyChange` compares dates only.) The device then forgets the old key file, and Face ID is offered again after the next unlock, also when the vault locked during that save |
| The file is another vault, damaged or out of reach | said; nothing is written |

**Always Merge Automatically** (menu of the vault in My Vaults, and the merge screen): the save itself reads the file, merges and
writes, when the plan has no conflict and the vault's key opens the file. It works for each save, the one of a lock too. With a
conflict it writes nothing and the screen opens. Not while an editor is open, whose draft is of the entry as it was. At most three
times in a row when the file keeps changing.

**After a merge** a section on top of the vault's list says what came from the file, in numbers, until it is hidden. After a lock it
waits, in memory, for the next unlock.

**The next `base`** is the version of the file that was merged, not the result: another device that has not seen the result yet
continues from that version (LOT-016, step 4). After an ordinary save it is what was saved.

## Interface
- Engine: `MergePlan.differences(_:)` → `[MergeDifference]`: the parts of an entry or a group that differ, by name. Empty when the
  engine takes the two versions for the same, but also for a setting and for an object that one version does not have: not an equality
  test. `MergePlan.lastChange(of:on:)`: the date of each version.
- App: `VaultSaveContext.base`; `MergedVault` (what to save, with what, and its report); `UnlockModel.startSave(merged:merges:)`;
  `AutomaticMerge`; `MergeModel` and `MergeFlow` (the screen's state), `MergeListing` (its lists), `MergeMessage` (its words).
  The page "Merge Rules", linked from the screen and from Settings, is `MergeRule` and `MergeRulesView` (#387).

## Data and compatibility
`vaults.json`: `mergesAutomatically` on a row, optional, off when absent. An older version ignores it.

## Tests
- `MergeDifferenceTests` (engine): each part, alone; every edit of 404 random pairs has a name.
- `MergeFlowTests`, `MergeShowingTests`, `AutomaticMergeTests`, `MergeGuardTests`, `MergeKeyTests`: the table above, the write and the file played. `MergeFileTests`: real
  files, from the conflict to the file read again; the lists; the words in both languages.

## Pending
- **Offline last-known-good copy**, the other half of #41: a lot of its own, proposed on #41 (it belongs with #95).
- A lock with a conflict to settle still loses the unsaved changes (`security.autolock_unsaved`). "Not Saved" and the merge screen warn of
  it, and the unlock says it. Keeping them is the owner's choice: #398.
- Backups made with the old key after a key change elsewhere: #209.
- Screenshots (iPhone, iPad, light, dark, largest text) and VoiceOver on a device: Mac session.
