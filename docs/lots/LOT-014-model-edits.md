# LOT-014: Model edits

- **Module / layer:** engine (`Packages/KDBXKit`, `Database/DatabaseEdits*.swift`)
- **Model:** Claude Opus 5.5 → Claude Fable 5.2 (review)
- **Difficulty:** medium
- **Issue:** #23  ·  **Depends on:** #22 (LOT-013, closed)

## Summary
The app can read and save a vault (LOT-013); it cannot change one. This lot gives the engine the edits every later
feature needs:
- create, update, move and delete entries and groups;
- an entry's history, kept within the vault's limits;
- the recycle bin, and restoring from it;
- custom icons, tags and attachments.

Each edit is a `mutating` method on `Database`, takes the time from the caller (`now:`), and keeps what the model
does not know (`UnknownXML`).

It ships in two parts:
- **Part 1**: entries, groups, history, moves, recycle bin.
- **Part 2**: custom icons, tags, attachments.

## Sources
- **S1. XSD** `KDBX_XML.xsd` ("KDBX 4.1 XML Schema", https://keepass.info/help/download/KDBX_XML.xsd, read 2026-12-14):
  - `TDeletedObjects`: "When the user deletes an object (group, entry, ...), an item is created in this list. When
    synchronizing/merging database files, this information can be used to decide whether an object has been deleted."
    It holds `UUID` and `DeletionTime`.
  - `TTimes/LocationChanged`: "Last date/time when the object has been moved (within its parent group or to a
    different group). This is used by the synchronization algorithm to determine the latest location of the object."
  - `TGroup/PreviousParentGroup` (and `TEntry`, "See TGroup"): "UUID of the group in which the current group was stored
    previously. This information can for instance be used by a recycle bin restoration command."
  - `TMeta/RecycleBinUUID`: "UUID of the group that is used as recycle bin. Zero UUID = create new group when necessary."
  - `TMeta/HistoryMaxItems`: "Maximum number of history entries that each entry may have. -1 means unlimited."
  - `TMeta/HistoryMaxSize`: "Maximum estimated size in bytes (in the process memory) of the history of each entry. -1
    means unlimited."
  - Comment on `KUuid`: "History entries typically have the same UUID as their parent entry."
  - `TTimes/LastAccessTime`: last access times "are not reliable, because an access is not considered to be a
    database change".
- **S2. KeePass help**, entry dialog, History (https://keepass.info/help/v2/entry.html#hst, read 2026-12-14):
  - "When modifying an entry, KeePass automatically creates a history entry, which contains the previous data."
  - The number of history entries and the history size per entry are limited.
  - History entries can be deleted one by one.
- **S3. `docs/specs/README.md` §3**: `PreviousParentGroup` is a 4.1 element, but it alone does not make KeePass write
  4.1. Deleted custom icons are logged in `DeletedObjects` in 4.1.
- **S4. KDBX-NOTES G6** (binary pool deduplication) and **G8** (version choice): LOT-013.

## Behaviour (part 1)
Edits address entries and groups by UUID. A UUID absent from the tree is a typed error
(`DatabaseEditError`), and the database is then unchanged: every edit is all-or-nothing.

- **Add** an entry or a group under a parent group:
  - unset `Times` fields get `now`: creation, last modification, last access, location changed;
  - a UUID already used in the tree, the zero UUID, or a UUID repeated inside the added subtree is refused.
- A tree read from a file may hold a group and an entry with one UUID (the reader does not refuse it): edits still reach
  that group, that entry and everything under them.
- **Update an entry** (S2):
  - the stored entry, without its own history, is appended to the history;
  - the new state keeps the stored `uuid`, `history` and creation time, and where the entry is (`PreviousParentGroup`,
    `LocationChanged`): a copy read before a move does not undo it;
  - last modification becomes `now`;
  - the limits are applied afterwards (below).
  - The caller calls `updateEntry` only when something changed: the engine does not diff (no snapshot of a no-op is
    detected).
- **Update a group**: its own fields; its entries, subgroups, creation time and location fields stay. Last
  modification becomes `now`.
- **History limits** (S1), applied after each update, oldest items removed first:
  - `HistoryMaxItems` ≥ 0 keeps at most that many items; −1 is unlimited.
  - `HistoryMaxSize` ≥ 0 removes items while the history's estimated size is above the limit; −1 is unlimited.
  - **Absent** limits remove nothing (G21).
  - The size estimate is G22.
- **Delete history items** of an entry, by index (S2). Nothing is logged in `DeletedObjects`: a history item has its
  entry's UUID (S1).
- **Move** an entry or a group to another group (S1):
  - `PreviousParentGroup` becomes the old parent and `LocationChanged` becomes `now`;
  - moving a group into itself or into one of its descendants is refused, and so is moving the root;
  - moving to the current parent does nothing.
- **Delete** an entry or a group:
  - **Recycle bin on**: `RecycleBinEnabled` is not "False" (G23), and the object is not already in the bin. The object
    is **moved** into the bin, with the move rules above.
    - If `RecycleBinUUID` is absent, zero, or names no group (S1: "create new group when necessary"), a bin group is
      created under the root first. A `RecycleBinUUID` naming the root (corrupt or crafted file) counts as naming no
      group (G24): otherwise every delete would be final and emptying the bin would wipe the vault. The caller gives its name, and `RecycleBinUUID` and `RecycleBinChanged` are set.
    - The result says `.recycled`.
  - **Otherwise** (bin off, or the object is already in the bin): it is removed for good. A `DeletedObject(uuid, now)`
    is appended for the object and for every group and entry below it (S1), once per UUID (a malformed file can
    repeat one, #196), and not for a UUID that another object of the tree still has (G27, #299). The result says
    `.deleted`.
  - Deleting the root, the bin group itself, or a group that holds the bin is refused (the bin cannot go into itself).
    Emptying the bin is its own command.
- **Empty the recycle bin**: every child of the bin is deleted for good, with the rule above. The bin group stays.
- **Restore** an object from the bin (`restoreEntry`, `restoreGroup`: the caller names the kind, as for delete, so a
  group and an entry sharing a UUID are each restorable, #195):
  - it moves to its `PreviousParentGroup` when that group exists and is outside the bin, otherwise to the root;
  - an object not in the bin is refused.

- **Deep trees**: a tree can be as deep as the save's read-back limit allows (4 096 levels), and an app calls the edits
  on any thread. Apple secondary threads have a 512 KiB stack (the LOT-013 crash). So nothing recurses once per level:
  - the walk down a path is iterative;
  - lookups go through `TreeIndex`, built iteratively with parent links, so paths are linear in the depth, not
    quadratic;
  - a subtree deleted for good is released one group at a time;
  - no edit copies the database: freeing the old copy of a path would recurse.
  - Limit: this covers the edits' own work. A `Database` or deep `Group` the app keeps, copies and drops on a 512 KiB
    stack still frees by recursion, with or without an edit: #191.

## Behaviour (part 2)
- **Tags**: `tagList` can be set on an entry or a group.
  - It is stored ';'-separated, the XSD's separator. KeePassXC 2.7.6 writes ',' (tags set as `web;sample` come out
    as `sample,web`: `Packages/KDBXKit/Tests/KDBXKitTests/Fixtures/keepassxc-2.7.6/password.expected.xml:63`,
    `MANIFEST.md` there), which still reads.
  - Each item is split again on ';' and ',', trimmed; empty items and repeats are dropped.
  - Group tags are a 4.1 feature: a vault with a tagged group is saved as 4.1 (G8).
- **Custom icons**:
  - `addCustomIcon(data, now:)` returns the UUID of an icon with the same data, or appends a new one.
  - Its `LastModificationTime` is set only when the vault is already 4.1: a timestamped icon would make a 4.0 vault
    save as 4.1 (G8). No name is set, for the same reason.
  - `removeUnusedCustomIcons(now:)` removes the icons that no group, entry or history item (at any depth) uses and
    returns their UUIDs in `Meta/CustomIcons` order, each once (a malformed file can repeat one, #196). It logs each
    in `DeletedObjects` only when the next save writes 4.1 (the file was 4.1, or a 4.1 feature such as a group tag is
    used now, as `outputVersion` decides): that logging is a 4.1 item (docs/specs/README.md §3), and a 4.0 vault
    stays 4.0 (G8). Limit: the gate is read at removal time; a 4.1 feature added after it does not log the icons
    removed before.
- **Attachments**:
  - `attachmentReference(content, protectInMemory:)` returns the pool index of an identical binary (same content and
    flag, G6) or appends one. The app puts `EntryBinary(key:ref:)` on the entry and calls `update`.
  - `Database.binaries` is append-only for callers (documented on the property): removing or reordering an element
    would shift the indices.
  - Pool indices stay stable in memory: no edit removes or renumbers a binary, so a reference the caller still holds
    (an entry copy read before another edit, an `attachmentReference` result) keeps naming the same content.
  - An edit records the references it releases (update: the stored state and its history, trimmed items included;
    removed history items; delete for good; emptying the bin) in an internal, non-persisted set.
  - A save compacts its own copy (`compactPool`, with the G6 deduplication): a binary is dropped when an edit
    released it and nothing (entry or history item, at any depth) refers to it at save time; references are
    renumbered in every entry and history item; a dangling one keeps its distance past the end; a negative one is
    left as is.
  - A binary unreferenced when the file was read and never released stays (G6). A deleted attachment does not stay
    in the file: a binary `attachmentReference` appends counts as released until something refers to it, so one
    handed out and never attached (or removed, offered again and cancelled) is not saved. Handing out an existing
    binary leaves its state as it is.
  - A dangling reference read from the file is not renumbered when a binary is appended: it may then name the new
    binary (G25).
  - Limit: a released binary's content stays in memory until the vault is reopened.

## Intended differences
- Absent history limits (G21) remove nothing. Removing history on a rule the file does not state would destroy user
  data.
- The engine does not check whether an update changed anything. The app's edit screen knows, so a duplicate snapshot
  is the caller's bug, not a silent rule.

## Data and compatibility
- No new persisted field.
- Edits write only existing XSD elements (`DeletedObjects`, `Times`, `PreviousParentGroup`, `Meta/RecycleBin*`).
- `PreviousParentGroup` is written whatever the version. S3: KeePass does not switch to 4.1 for it, and the writer
  keeps the G8 choice.

## Tests
Engine, `DatabaseEditTests` (Linux), each seen red first:
- **Add**: times filled, and a times value already given is kept. Refusals: duplicate UUID (in the tree or inside the
  added subtree: two entries, two groups, a group and an entry, an entry with its group's UUID), zero UUID, unknown
  parent. A group and an entry sharing a UUID in the tree, in either order: both stay reachable for read, update and
  delete, and both restorable from the bin, the other one in or out of it (#195).
- **Update**:
  - a snapshot is appended, history and UUID are kept, creation time is kept, last modification is `now`;
  - limits: items and size, each with −1 and absent;
  - creation time and location kept, also from a copy read before a move;
  - deleting history items by index.
- **Move**:
  - `PreviousParentGroup` and `LocationChanged` are set;
  - refusals: into itself, into a descendant, the root;
  - a move to the same parent is a no-op.
- **Delete**:
  - into an existing bin;
  - bin created when missing, zero, dangling or the root;
  - bin disabled → `DeletedObjects` for the whole subtree;
  - delete inside the bin and inside a group in the bin;
  - `DeletedObjects` in document order, with sibling groups, deleting a group and emptying the bin;
  - refusals: root, the bin itself;
  - all-or-nothing on error.
- **Empty bin**; **restore** an entry or a group to the previous parent, to the root when the previous parent is gone
  or in the bin, from a group nested in the bin, and refused for an object outside the bin.
- **Round trip**: edit, save (LOT-013), reopen, and the edits are there, `DeletedObjects` included.
- **Deep tree**, a chain of 4 096 groups, on a 512 KiB stack: update, move, recycle, and delete for good. It is seen
  crashing with the recursive walk and with the deleted subtree released by recursion.
- **Mutation pass** over the rules: 19 mutations by the author; the review's 12 more (8 survived the first tests,
  `DatabaseEditRuleTests` now pins them) and the review fixes (4); the second review's 5 surviving mutations, now
  pinned, and the cross-type indexing fix (its revert and one more mutation); each one fails a test.
- **Part 2** (`DatabaseEditAssetTests`):
  - tags set and normalised;
  - icons deduplicated, timestamped only in 4.1, kept when used by an entry, a history item or a group, logged
    when removed;
  - pool deduplication by content and flag;
  - icon removal logged only in a 4.1 vault, returned and logged in `Meta/CustomIcons` order;
  - `DatabaseEditPoolTests`, on the saved and reopened file: binaries dropped after update, history removal,
    trimming (a binary only a trimmed history item held), delete and emptying the bin, and kept while a history item
    uses them; references renumbered in root entries, every sibling group and history items; a dangling reference
    keeps its distance; a negative one stays (save copy);
  - `DatabaseEditPoolRefTests` (review round 2 of #192), handed-out binaries: appended and never attached →
    dropped; removed, offered again and cancelled → dropped, on the next save too; offered (fresh or released) then
    attached → kept; unreferenced on read and offered → kept (G6); a dangling reference names an appended binary
    (G25);
  - reference walks (same suite and `DatabaseEditAssetTests`): a binary only a nested history item (history of a
    history item) refers to is kept; a released binary referenced only from a second sibling group or a group's
    second entry is kept; an icon used only from a second sibling group or by a nested history item is kept; a 4.0
    vault with a tagged group logs a removed icon;
  - stale references (review round 1 of #192): an entry copy read before another entry is deleted for good, a copy
    read before its own history is removed, an `attachmentReference` result held across another edit: each keeps its
    content after save and reopen, with no orphan binary; in memory the pool is unchanged;
  - round trip with an attachment, tags and an icon, still 4.0.
  - #196: an unused icon repeated in `Meta/CustomIcons` is returned and logged once; a UUID two deleted objects share
    is logged once (`sharedUUIDLoggedOnce`); a released binary before one only a nested history item holds is
    dropped and the nested reference renumbered (`nestedHistoryRenumbered`, CodeRabbit on #192: it alone kills a
    save that skips the history item's own history).
  - Its own mutation pass (15 mutations, the iterative walk included) fails a test each time. Review round 1: the
    review's 5 surviving mutations and 12 more on the new rules (release per edit, save-time reference check over
    history and every group, dedup hit, stable indices, icon gate and order) each fail a test. Review round 2: its
    surviving mutation (the walk visiting only the first child group) and 9 mutations of the new rules (history
    depth and every entry in the reference and icon walks, new binary released, existing binary's state, icon gate on
    the saved version) each fail a test. Review round 3: its 4 surviving mutations (the item walk visiting only the
    first or the last entry, or history item; the icon log gated on 4.1 features alone) each fail a test
    (`middleItemsKeepBinary`, `iconRemovalLoggedIn41WithoutFeature`).

## Pending
- KeePass 2.62 black-box check of the recycle bin group it creates (name, icon, auto-type and search off): LOT-015
  (#24). Until then, the engine only takes the name from the caller and sets nothing else on the new group.

## Lessons
Shipped in #190 (part 1) and #192 (part 2).

- **Test on the small stack.** Linux threads have 8 MiB of stack and hid a stack overflow that macOS (Swift Testing
  threads, 512 KiB) caught. The deep-tree test now runs entirely on a 512 KiB thread.
- **A value kept alive across a copy-on-write edit** (the old tree) makes that old deep tree free by recursion when it
  is released. Drop it in a way that does not recurse, or test with the deep tree.
- **Do not renumber a shared index in memory.** Renumbering the binary pool broke the references callers still held.
  Indices are now stable in memory and the pool is compacted in the save copy only.
- **Mutation testing found surviving rules in every review round**: the reviewers' mutations that passed every test
  were 8 then 5 in part 1, 5, 1 and 4 in part 2, after the author's own passes (19 and 15 mutations, all killed). The
  reviewers' own mutations were the most useful findings.
- **Part 2 needed 4 review rounds**, the 4th asked for by the owner. Plan the budget for a part with several
  interacting rules (tags, icons, attachments, pool).
- **A fix can add a regression.** The cross-type UUID indexing fix introduced one that only the next review caught:
  re-run the full mutation set after a fix, not only the case it targets.
