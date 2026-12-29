# LOT-040: Edit screens (entry, group; the generator reused)

- **Module / layer:** engine (part 1), app (part 2), storage hand-off (part 3)
- **Model:** Claude Opus 5.5 (kadbix.cloud.lot.040) → Fable 5.2 (review)
- **Difficulty:** medium, split into three parts
- **Issue:** #39 (owner feedback F6, on #39)  ·  **Depends on:** LOT-014 #23 (closed). M2/M3 (#5, #6) are not
  closed: the owner asked to start now (docs/DECISIONS.md `plan.edit_first`). Part 3 depends on LOT-041 #40.

## Summary
The owner wants to edit a vault once it is open (F6, #39: "when a database is open, it must be possible to edit it").
LOT-014 gave the engine its edits. This lot gives the editor a model it can bind to, then the screens, then the save.

| Part | Content | Where | PR |
|---|---|---|---|
| 1 | `EntryDraft`: a draft of an entry (or of a new one), validated, applied through the LOT-014 edits | engine, Linux | `lot/entry-edit-1` |
| 2 | SwiftUI entry editor and group editor; the generator sheet on the password field | app, `compile-check` draft | #211 (`lot/entry-edit-2`) |
| 3 | Hand-off to the LOT-041 save (verify, backup, coordinated replace, read back) | app + storage | after #40 |
| later | Icon picker, attachments (add, rename, remove), history view and restore | engine API exists (LOT-014 part 2) | issues to file |

## Sources
- **S1. XSD** `KDBX_XML.xsd` ("KDBX 4.1 XML Schema", https://keepass.info/help/download/KDBX_XML.xsd, read 2026-12-15):
  - `TEntry/String` (`TProtectedString`) and the attribute group `GProtectedData`: the per-value `Protected` flag;
  - `TMemoryProtectionConfig`: "describing which standard fields should be protected";
  - `Meta/DefaultUserName`: "User name that is used by default for new entries";
  - `TTimes/LastAccessTime`: "last access times are not reliable, because an access is not considered to be a
    database change"; `UsageCount`: "Cf. LastAccessTime";
  - `TTimes/Expires`, `TTimes/ExpiryTime`.
- **S2. KeePass entry help** (https://keepass.info/help/v2/entry.html, read 2026-12-15):
  - custom string fields: "The name must be unique (within the entry)";
  - tags: "Multiple tags have to be separated by commas (or semicolons)";
  - "Expired entries are not deleted/moved automatically";
  - History: "When modifying an entry, KeePass automatically creates a history entry" (via LOT-014 `update`).
- **S3. KeePass security help** (https://keepass.info/help/base/security.html, read 2026-12-15): process memory
  protection covers "entry passwords, but not user names, notes" (KDBX-NOTES G26).
- **S4. Standard fields** Title, UserName, Password, URL, Notes: docs/specs/README.md §1.4; F6 answer on #39.
- **S5. Fixture** `keepassxc-2.7.6/password.expected.xml`: an empty standard field is written (`Notes`, lines
  172-173); `MemoryProtection` protects only the password (lines 16-22).
- **S6. LOT-014** (docs/lots/LOT-014-model-edits.md): `update` keeps the history and its limits (G21, G22), `add`
  fills the times; KDBX-NOTES G4 (unknown XML kept).

## Behaviour (part 1: engine)
`EntryDraft` (`Packages/KDBXKit/Sources/KDBXKit/Database/EntryDraft.swift`, `EntryDraft+Types.swift`,
`EntryDraft+Build.swift`, `EntryDraft+EqualKeys.swift`) is a value type an edit screen binds to.

- **Built**:
  - `EntryDraft(editing: uuid, in: database)` from an entry of the tree; nil when it is not there;
  - `EntryDraft(newEntryIn: group, of: database)`, blank, with a fresh UUID:
    - the five standard fields;
    - the user name is `Meta/DefaultUserName` (S1);
    - the password is empty (decision `entry.new_password_empty`, #206; KeePass generates one, S2);
    - each standard field takes the vault's protection (G26).
- **Edited**:
  - `title`, `userName`, `password`, `url`, `notes` (also `draft[.password]`), each a `Value(text:isProtected:)`;
  - `customFields`: add, rename, remove, change the value or the protection;
  - `tags`;
  - `expires` and `expiryTime`.
  - A file may repeat a key. The first field with a standard key is the standard field; later ones are listed as
    custom fields, as read.
  - **Not text**: a stored protected value that is not UTF-8 shows as empty `text` with `isNotText` true (on `Value`
    and `CustomField`, read-only). It is kept byte for byte until `replace(with:)` or `clear()` is called: setting
    `text` does not end it, so a binding that writes the same text back cannot drop the bytes. Text set without
    `replace(with:)` is refused (`notText`), not silently dropped.
  - **Comparing values**: `Value ==` compares the text's UTF-8 bytes and both flags, as `apply` does.
  - **Field identity**: the draft owns the link from each custom field it hands out (by `id`) to the stored field it
    edits. A field from another draft (an old draft carried over after `.entryChanged`, another entry's draft), or a
    second copy of a field in the list, counts as an added field: it never edits a stored field by position.
- **Protection**:
  - a stored value keeps its own flag;
  - a value the entry does not have yet (a new entry, or a standard field the entry lacks) follows
    `Meta/MemoryProtection`. Absent: the password is protected and the others are not (G26);
  - a new custom field is protected only when the caller asks.
- **`hasChanges`**: true when `apply` would write something. That covers a field value, key or protection flag; a
  field removed or added; the tag list, compared as a set after the stored normalisation (split on ';' and ',',
  trimmed, empty items and canonical repeats dropped, on both sides, then compared as bytes); the expiry flag or
  date. A value changed and then set back is no change. A
  standard field the entry lacks, left empty, is no change.
- **Text compared as bytes**: a value, a key or a tag changed when its UTF-8 bytes change. `String ==` is canonical
  equivalence: a password stored as `cafe\u{301}` and retyped as `caf\u{E9}` would read as unchanged and the edit
  would be lost. Key **lookup** stays canonical, as `Entry.field` finds keys: two keys that differ only in normal form
  are one key for `reservedKey` and `duplicateKey`. For a key added or renamed, so are two keys KeePass takes as
  equal (`Straße`, `Strasse`; decision `entry.equal_keys`, #340, exact list in KDBX-NOTES G31).
- **`validate()`**: returns `[EntryDraftIssue]` in field order, empty when the draft can be applied.
  - **Checked keys**: only keys the draft adds or renames. A copy of a stored field counts as added. Keys a file
    already repeats, or that KeePass takes as equal, stay as read.
  - `emptyKey`: the key is empty or white space only.
  - `untrimmedKey`: the key starts or ends with white space (`" PIN"`, `"Title "`). Refused, not trimmed: the key
    stored is the key typed, and `"Title "` is not silently turned into a standard key.
  - `reservedKey`: the key is a standard key, or KeePass takes it as one (`Paßword`). Keys are case-sensitive, as in
    `Entry.field`.
  - `duplicateKey`: another field of the entry has the key (S2), or one KeePass takes as equal to it.
    Limit: only custom keys are typed, so only they are checked. An entry with no `Password` field but a stored
    custom `Paßword` gets a `Password` next to it when a password is typed: refusing would block the password.
  - `unwritableCharacter(field)`: a value written in clear holds a character XML 1.0 cannot carry (a control
    character other than tab, LF and CR, U+FFFE, U+FFFF); `unwritableKey(id)`: a custom key does. The check is the writer's own
    (`DatabaseXMLWriter.canWrite`, the test `escape` makes), so a save never refuses what the draft accepted. A
    protected value is masked, so any text goes. `unwritableTag(tag)` is the same for a tag.
  - `expiryWithoutDate`: `expires` is on with no date.
  - `notText(field)`: a value that is not UTF-8 (`isNotText`) would be written in clear, is copied into a new field,
    or has text set without `replace(with:)`.
- **`apply(to: &database, now:)`**: returns whether it wrote anything.
  - **Errors**: it throws `EntryDraftError`, and the database is then unchanged:
    - `.invalid(issues)`;
    - `.entryChanged(uuid)`: the stored fields (count, keys, value bytes, protection), tags or expiry differ from the
      draft's starting point, so another edit came first. The app makes a new draft;
    - `.inRecycleBin(uuid)`: the entry was deleted into the recycle bin (on by default, G23) after the draft was made,
      or the group a new entry goes to is the bin or inside it. An edit there would be silent: the user restores the
      entry or picks another group first. A draft made while the entry is already in the bin edits it there: the user
      opened that entry. The bin is the group `RecycleBinUUID` names, as LOT-014 `binUUID` and `restore` read it,
      whatever `RecycleBinEnabled` says: with the bin off (G23), the former bin group still gives `.inRecycleBin`,
      and its entries can still be restored;
    - `.edit(DatabaseEditError)`: the entry or group is gone, or the UUID is in use (a new draft applied twice).
  - **New entry**: LOT-014 `add`. The times are set to `now`: creation, modification, access, location.
  - **Existing entry**: it writes over the **current** stored entry, so edits made outside the draft since then are
    kept (icon, attachments, history removal, move, access time and usage count). It writes nothing when nothing changed: no history item, no new
    time. Otherwise it calls LOT-014 `update`, which snapshots the stored state into the history, applies the history
    limits and sets the modification time to `now`.
  - **Times**: the last access time and the usage count are left as they are (S1: an access is not a database
    change). Turning `expires` off keeps the stored expiry date (S2: expiry has no automatic effect, and the date comes
    back when it is turned on again).
  - **Kept as stored**:
    - the place of each stored field and its unknown XML (G4), also when it is renamed;
    - an unchanged value, byte for byte (a protected value that is not UTF-8 included);
    - everything the draft does not edit: icon, colours, `QualityCheck`, override URL, attachments, auto-type, custom
      data, history, unknown elements and attributes.
  - **Field order**: added standard fields come after the stored fields, in standard order, then the added custom
    fields in draft order. The draft does not reorder stored fields.

## Behaviour (part 2: app, PR #211)
- **Where the database lives**: `UnlockModel` keeps the opened `Database` (the opener returns it) and builds the
  outline from it. An edit applies to that `Database` in memory, rebuilds the outline, bumps `revision` and sets
  `hasUnsavedChanges`. Reopening an open vault is refused, so it never drops the edits. The session handles each open
  once (`opens`), so an edit does not re-record the vault as opened.
- **Not saved, said**: the vault's list opens with a "Not Saved" section, and the toolbar has Save (LOT-041 part 3).
  Lock with unsaved edits asks first ("Discard Changes and Lock" / "Keep Editing"). Leaving the vault
  for My Vaults is refused while there are any (#253, `ui.vault_back`). Leaving the app, and a vault that locks by itself,
  save them (LOT-041); an editor whose Done was not tapped is not saved, and the unlock screen says so.
- **Entry point** (decision `entry.edit_entry_point`, #167):
  - an **Edit** button (`.primaryAction`) in the navigation bar of the entry detail. The editor then takes the
    detail's place in the same screen, with Cancel and Done and no Back button, as in Apple Contacts and Passwords;
  - a tap on a field's value still copies it (decision `entry.tap_action`, #167);
  - the entry screen (`EntryScreen`) reads the entry from the `Database` after `revision`, so an edit that keeps the
    title (the outline then stays equal) still redraws it: the detail never shows, or copies, an old value.
- **New entry**: "New Entry" (+) in the vault's toolbar for the top group, and in a group row's context menu for that
  group. The editor opens in a sheet (a form sheet on iPad) from `EntryDraft(newEntryIn:of:)`; the password starts
  empty (`entry.new_password_empty`, #206).
- **Entry editor** (`EntryEditorModel`, `EntryEditorView`):
  - every draft field, each with its name above it. Protected values are secure fields with Show and Hide. A shown
    value is hidden again when the editor goes or the app leaves the foreground.
  - The reveal follows decision `entry.reveal_default` since #167: 30 s, or the toggle when chosen, the same
    `RevealState` as the detail's. A revealed value whose field has focus, and that was edited in the last 30 s, is
    spared at its deadline: it stays shown until 30 s after its last edit (`expire(at:sparing:)`, edits reported by
    `edited(_:at:)`). A focused value left idle hides on time, so a shown secret always has a bound (review round 2 of
    #216). Hiding it
    under the user's fingers would swap the text field for a secure one, drop the focus, and a secure field can clear
    its content at the next keystroke (review round 1 of #216). Leaving the editor, the lock and the background still
    hide it at once.
  - custom fields: add, rename, swipe to delete, protect; multi-line values. A one-time-password secret is a hidden
    value with its eye button even when the file stores it unprotected (`CustomField.hidesValue`, LOT-017), and is
    edited only once shown (`CustomField.isLocked`): iOS empties a secure field at the first key;
  - the other hidden values can be typed over. iOS empties the field at the first key after it takes the focus, and shows only
    dots: the editor says that the value was replaced, and puts it back on request (`TypedOver`, decision `entry.typed_over`, #217).
    Kept in memory until Done, Cancel or a lock; a value lost twice comes back one step at a time.
    Putting it back drops what was typed instead, as asked: that is not kept;
  - tags typed as text, split by the engine's `TagList`; expiry as a toggle and a date picker. Expiry turned on with
    no date starts at now; turned off again, that seeded date goes, so on then off is no change;
  - no automatic capitalisation on the user name, the password, the URL, custom keys and values, and tags;
  - every `EntryDraftIssue` under its field, in English and French; issues and `hasChanges` are worked out once per
    change of the draft;
  - a value that is not text shows "Binary value, not shown" with Clear (`clear()`); no text field is bound to it.
- **Done and Cancel** (`EditorChrome`, shared by both editors): Done is enabled when the draft has changes and no
  issue. Cancel asks ("Discard Changes" / "Keep Editing") when the draft has changes, and also when the user's input
  is an issue without being a change (text typed into a value that is not text): `confirmsCancel`. A sheet in either
  state is not swiped away.
- **When Done is refused** (`EditorNotice`, an alert):
  - `.entryChanged`, or a group changed elsewhere: the editor reloads and says so. It never overwrites;
  - entry or group gone: nothing changed, the editor closes;
  - `.inRecycleBin`: nothing changed, and the editor stays with what was typed. The alert offers "Restore the Entry"
    (then Done goes on), or "Choose Another Group…" for a new entry (#213);
  - anything else: nothing changed, the editor stays.
- **Generator**: a button next to the password opens `GeneratorView(model:purpose: .use { … })` in a sheet. "Use
  Password" sets `draft.password.text` (#97, comment of 2026-12-07 on #39).
- **Group editor** (`GroupEditorModel`, `GroupEditorView`, in a sheet from the group row's menu): name, notes, tags,
  written over the group as it is now through LOT-014 `update(_ group:now:)`.
  - Text is compared by its bytes, in the change check and in the stale check: another Unicode form is a change.
    Tags are compared as the group would store them (`tagList` drops a repeat in another Unicode form), so typing
    a tag twice is not a change (review of #211).
  - A change made elsewhere to these fields reloads the editor.
  - Text the file cannot store (`Group.unwritableFields`, the writer's `canWrite`, #212) is shown under its field
    and keeps Done disabled.
  - No group draft: these three fields need none.
  - The top group has no row: the header over the list shows its name with an Edit button (#213). The editor says that
    this name is not the vault's title (#114).
- **Recycle bin**: inside it no new entry and no group edit; its items have Restore and Move (#213).
- **Restore** (#213): on an entry or a group inside the bin, at any depth, through LOT-014 `restoreEntry` and
  `restoreGroup`. The item goes to its `PreviousParentGroup` when that group exists outside the bin, otherwise to the
  top group. An alert says where it went and, for the top group, what was wrong with the other: not known or gone, in the
  bin, or a repeated UUID.
  - A group whose UUID repeats (or one below it) takes nothing, restored or moved: the item would be read-only there and
    could not leave. One rule for both, `Database.destinationProblem` (review of #298), which `Database.move` checks itself
    (#300).
  - The alert does not say "original group": an entry restored out of a deleted group goes to the group it was in before
    that one, the only one the file records for it.
  - "Restore the Entry" in the editor says the place too, once the editor's own notice is read.
  - A bin that is turned off (G23) is listed as any group; what it holds can still be restored.
    That group itself has "Empty Recycle Bin", and no Move or Delete (#300).
- **Move** (#213): "Move…" on any entry or group, in the bin or not, opens a group picker; a tap on a group moves
  (`moveEntry`, `moveGroup`).
  - The picker lists every group in document order (`Database.moveDestinations`). A group that cannot be chosen is
    shown with its reason: the current one, the moved group, what it holds, a repeated UUID.
  - The recycle bin and what it holds are not listed: moving there is deleting (below).
  - The top group and the recycle bin do not move; a destination that is gone, and a move during a save, are refused.
    Each refusal has its text (`PlaceMessage`); nothing is written.
- **Delete** (#299): "Delete" on any entry or group, and "Empty Recycle Bin" on the bin. The engine says what it would do
  before it does it (`Database.deletion(of:)`: to the bin or for good, how many entries and groups), and does just that
  (`Database.delete`), through LOT-014's edits.
  - **To the bin** (the bin is on and does not hold the item yet): done at once, since Restore undoes it, and said, with how
    much a group took along. A vault without a bin gets one, named in the user's language.
  - **For good** (the item is in the bin, or the bin is off): asked first, in an alert with how much goes, and with why when
    the bin is off. An answer is to what was asked: if that changed meanwhile, it is asked again.
  - **Refused**, with its text, and nothing written: the top group; the bin (it is emptied); a group that holds the bin; an
    item that is gone; a bin that is empty; anything during a save; an item whose UUID repeats; for good, what holds such an
    item (a screen shows one object for both, so the user cannot have seen what goes); a delete to a bin whose UUID repeats
    (the item could not come back).
  - From the entry's own screen, the list comes back. An editor or a picker on something deleted meanwhile says so and
    writes nothing.
- **Where they are** (#213, #299): a row's menu and its swipe; on an entry's screen, visible toolbar buttons for Restore and
  Move, and Delete Entry at the end of the list (no "…" menu, #193).
  The picker's sheet and the alerts are on the navigation stack, so they show over the list and over an entry.
- **Nothing of a vault is asked, done or said once it is locked, or left unlocked for My Vaults** (#300, `ui.vault_back`):
  Restore, Move and Delete do nothing while it is not on screen. The messages that
  name an entry or a group go through `PlacesModel.say`, which drops them unless the vault they are about is still open and was
  not left. What waits (after an editor's notice, after a question), and the answer to a question, keep the visit they are
  about, so they do not reach another vault, nor the same one shown again.
- **Leaving after a delete** (#275): a delete is an unsaved change, so My Vaults is refused until it is saved or discarded.
- **Edits like the others**: a restore, a move or a delete is in memory and marked as not saved, until Save (LOT-041). A lock closes
  the picker; no draft is lost with it.
- **Repeated UUIDs** (a file where two groups, or two entries, share a UUID; `Database.uneditableUUIDs`): such a
  group or entry, and every group and entry below such a group, is shown but read-only (no New Entry, no Edit Group,
  no Edit; a line says why), since an edit by UUID could change the other one or miss. Entries are read over the
  whole tree (`Database.firstEntry`), as the outline lists them. Review of #211.
- **Expiry date out of the picker's range** (before year 1 or after 9999): the picker starts from now and a line says
  the stored date cannot be shown; `KDBXTimestamp.date` converts any stored value without overflow (review of #211).
- **Outline ids**: `OutlineRowID` = kind + UUID + occurrence (unique when a file repeats a UUID). A group keeps its
  expanded state when rows are inserted or removed (note from the review of #118, on #39).

## Behaviour (part 3: save hand-off)
- **Path**: `apply` changes the in-memory `Database`. The app then saves it through LOT-041 (#40): verify, backup,
  coordinated replace, read back.
- **When**: on the Save button, not on each Done. An edit that is not saved is never presented as saved.
- **Save failure**: the in-memory edit stays, Save stays, and a message says why and what the file holds
  (docs/lots/LOT-041-write-protocol.md, part 3).

## Error behaviours
- **Draft of a missing entry**: `EntryDraft(editing:in:)` returns nil; the screen shows "Entry Not Available", as the
  detail does.
- **Invalid draft**: `apply` throws `.invalid`, with one issue per field. The database is unchanged.
- **Stale draft** (the entry's fields edited elsewhere first): `.entryChanged`, with nothing written.
- **Entry deleted for good, or group gone, before apply** (bin off, or emptied): `.edit(.unknownEntry)` or
  `.edit(.unknownGroup)`.
- **Entry deleted into the recycle bin before apply** (the default, G23), or a new entry's group now in the bin:
  `.inRecycleBin`, with nothing written.
- **Text a save would refuse**: `.invalid` with `unwritableCharacter` or `unwritableTag`, before anything is written.
- **New draft applied twice**: `.edit(.uuidInUse)`. The entry is added once.
- **No change**: `apply` returns false and writes nothing.

## Acceptance criteria
- Given an entry, when a draft edits fields, tags and expiry and is applied, saved and reopened, then every field,
  flag and date reads back as edited.
- Given an edit, when it is applied, then the history holds the previous state and the vault's limits apply.
- Given a draft with no change, or a change set back, when it is applied, then no history item is added and the
  modification time is unchanged.
- Given a custom key that is empty, standard or repeated, when validated, then the matching issue is returned and
  `apply` writes nothing.
- Given protected fields, when the entry is edited and saved, then each field keeps its protection, and a toggle is
  saved.
- Given a group, when a new-entry draft is applied, then the entry is in that group: five standard fields, the default
  user name, the vault's protection, times set.
- Given unknown XML and fields the draft does not edit, when the entry is edited and saved, then they are kept.

## Intended differences
- The draft leaves the last access time and the usage count alone (S1).
- KeePass 2.x behaviour on an edit is not checked black-box (no capture). That check is LOT-015 (#24).
- Turning expiry off keeps the date instead of clearing it. The flag alone says whether the entry expires (S1, S2).
- Key uniqueness is checked case-sensitively and up to Unicode canonical equivalence, as `Entry.field` finds keys.
  Whether KeePass compares keys ignoring case or normal form is not documented; it is listed under Pending.
- A new entry's password starts empty, where KeePass generates one (S2): owner decision `entry.new_password_empty`
  (#206).
- A tag list in another order is no change: tags are a set to the user (S2), and rewriting the stored order would
  add a history item for nothing.

## Data and compatibility
- No new persisted field. The draft writes only existing XSD elements: `String`, `Tags`, `Times/Expires`,
  `Times/ExpiryTime`, through LOT-014.
- **Limit**: an unknown element of an entry is kept with its position among the entry's children (G4). A field added
  before it moves it by one place in the output; its content is kept.
- A draft holds values as `String`, as `EntryValue.text` already does for display: these copies are not wiped
  (AGENTS.md §3.8).

## Tests
`EntryDraftTests`, `EntryDraftTextTests`, `EntryDraftStaleTests`, `EntryDraftProtectionTests` (Swift Testing, Linux,
38 tests; two of them run with 6 and 3 arguments):
- **Draft of an entry**: its fields, customs, tags and expiry; no change; nil for an unknown UUID.
- **Round trip**: draft, apply, `KDBXDatabase.save`, open. The fields, order, protection, tags and expiry come back.
- **History and times**:
  - a snapshot, with the modification time set and the creation, access, usage count and location kept;
  - `HistoryMaxItems` applied across three edits.
- **No change**: no write, and also after a change set back; tags compared as a set after normalisation; expiry off
  keeps the date.
- **Text**:
  - a value, a key and a tag retyped in another normal form are changes, written as typed; keys that differ only in
    normal form collide, also when the draft renames one only in normal form; stored tags repeated in two normal forms
    are no change; `Value ==` tells NFC from NFD;
  - characters the writer refuses, on standard values, custom keys and values and tags; tab, LF, CR and protected
    values accepted and read back after a save;
  - keys with leading or trailing white space refused.
- **Validation**:
  - empty, reserved and duplicate keys, and expiry without a date, with nothing applied;
  - keys KeePass takes as equal (`EqualKeyTests`, #340): refused when typed or changed, left alone when both are in the
    file; `Token` next to `token` valid; every pair of `Fixtures/keepass-2.62-keys/pairs.tsv`, in both orders;
  - keys repeated in the file stay as read;
  - a copied field is checked as a new one;
  - a field carried from an old draft into a fresh one, after the entry lost a field (no crash), and a field from
    another entry's draft: both added, never bound to a stored field by position.
- **Stale drafts**: refused after another edit of the fields, also with `HistoryMaxItems` 0, and for each of protection,
  an added field, value bytes, tags, `expires` and the expiry date, and for a value, a key and a tag changed only in
  normal form. Edits outside the draft (move, icon, history
  removal, access time, usage count) are kept.
- **Recycle bin** (on, the default): an entry deleted into the bin after its draft gives `inRecycleBin`; a draft made
  in the bin edits there; a new entry for a group in the bin, or for the bin, gives `inRecycleBin`.
- **Gone**: a deleted entry (bin off) gives `unknownEntry`; an unknown group for a new entry gives `unknownGroup`.
- **Protection**:
  - a new entry follows `MemoryProtection`, absent and set (G26);
  - a missing standard field takes it when filled;
  - toggles survive a save;
  - a non-UTF-8 protected value, custom or standard: `isNotText`, kept byte for byte (also when "" is written back
    through `text`), `notText` when made plain, copied or given text without `replace(with:)`, and ended by `clear()`
    or `replace(with:)`.
- **New entry**: five standard fields, the default user name, times (location included), tags, expiry; added once; an
  invalid one is refused.
- **Preservation**: unknown elements and attributes (entry, field `Key` and `Value`), icon, colour, `QualityCheck`,
  auto-type, custom data, attachments and history, after a save.
- **Mutation passes**, each mutation failing at least one test:
  - round 0, the author's 19 mutations: protection default; staleness check (removed, or comparing keys only); writing
    over the draft's base; the no-change guard; reuse of an unchanged value; protection toggle; key checks; expiry
    check; ordered tag comparison; default user name; added standard fields (dropped, or plain); removed field kept;
    times dropped, expiry not written; `notText` off; a copied field editing the stored one;
  - review round 1 (#203): the reviewer's 13 mutations, 8 of which survived the first tests (staleness without the
    field count, protection, tags, `expires` or expiry; an invalid new draft applied; times taken from the base;
    `notText` off for standard fields; tags compared without normalising), and 15 more on the round's fixes (bytes
    against `String ==` for values, keys and tags; field identity by position; a copy editing the stored field; the
    writer check off for values, keys and tags; spaces in keys; the bin checks; `isNotText` kept after the text is
    set, accepted on a copy, or rewritten);
  - review round 2 (#203): the reviewer's 19 mutations, 4 of which survived (the stale check, a renamed key and the
    field identity compared with `String ==` or by position; the last is equivalent: `min(origin, count - 1)` is
    `origin`), adapted to the round's changes, and 6 more (`clear()` keeping the flag, a `text` setter ending it, text
    accepted on a binary value, `Value ==` canonical, stored tags not normalised, a key issue reported as a value
    one): all killed but the equivalent one.

### Restore, move, top group (#213)
- Engine: `DatabasePlacesTests` (what can be restored, bin on and off; what cannot move; destinations with their
  refusals, repeated UUIDs, a tree 4 096 levels deep; where a restored item went; a new-entry draft sent elsewhere).
- App: `PlacesModelTests` (from the session to the open vault, refusals, save, lock, a round trip through the file, the
  editor's way out of the bin), `PlaceMessageTests` (words in both languages, names as written).

### Delete, empty the bin (#299), messages after a lock (#300)
- Engine: `DatabaseDeletionTests` (to the bin, for good, the bin's contents, each with its count; refusals with the model
  unchanged; repeated UUIDs; what is logged; a tree 4 096 levels deep).
- App: `DeleteModelTests` (from the session to the open vault: done, asked, asked again, refused, during a save, across a
  lock; the file read back after Save, a device lock and leaving), `PlacesLockTests`, `PlaceMessageTests`, and
  `AlertOrderTests` (a second alert shows after the first, on a real window).

### Part 2 (app, Swift Testing; run on the Mac)
- `EntryEditorTests`:
  - Done and Cancel enablement; a change set back;
  - custom key issues;
  - Done applies (outline, password, tags, history, not saved);
  - a lock drops the edits;
  - a stale draft reloads;
  - an entry that is gone;
  - a new entry;
  - tags as a set;
  - expiry seeded, then taken back; a stored date kept.
- `EntryEditorEdgeTests`:
  - an untrimmed key and an unwritable tag;
  - a binary value cleared and saved;
  - a new entry in the bin refused;
  - text typed into a binary value: no change, but Cancel asks (`typedIntoBinaryAsksOnCancel`).
- `GroupEditorTests`:
  - rename, notes and tags as a set;
  - a stale group reloads;
  - a group that is gone;
  - the session's editors dropped on lock;
  - an edit is not an open.
- `EditRefreshTests`:
  - a password-only edit notifies the entry screen;
  - group text the file cannot store is refused (#212);
  - group text compared by bytes;
  - no unlock over an open vault.
- `OutlineRowIDTests`: ids stable on insertion; repeated UUIDs unique.
- `ReviewRound3Tests`: an entry below a repeated group is shown and read-only; repeated group and entry UUIDs, and a
  group below a repeated one, are read-only; group tags compared as stored; an expiry the picker cannot show.
- Engine (Linux): `EditorValueTests` (a date to a timestamp; tag splitting; extreme timestamps), `GroupTextCheckTests`
  (the group check, which agrees with the save) and `DatabaseReadLookupTests` (`firstEntry`, `repeatedUUIDs`, `uneditableUUIDs`).

## Pending
- **Part 2**: the Mac build, the app tests and screenshots (PR #211, `compile-check`).
- **Case and normal form of custom keys**: whether KeePass refuses a key that differs from another only in case or in
  Unicode normal form (black-box, LOT-015 #24).
- **New entry defaults KeePass sets**: the icon and auto-type are not set by the draft (the password is decided:
  `entry.new_password_empty`).

## Lessons
