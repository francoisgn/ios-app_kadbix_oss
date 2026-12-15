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
| 2 | SwiftUI entry editor and group editor; the generator sheet on the password field | app, `compile-check` draft | next |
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
`EntryDraft` (`Packages/KDBXKit/Sources/KDBXKit/Database/EntryDraft.swift`, `EntryDraft+Build.swift`) is a value type an edit screen binds to.

- **Built**:
  - `EntryDraft(editing: uuid, in: database)` from an entry of the tree; nil when it is not there;
  - `EntryDraft(newEntryIn: group, of: database)`, blank, with a fresh UUID:
    - the five standard fields;
    - the user name is `Meta/DefaultUserName` (S1);
    - each standard field takes the vault's protection (G26).
- **Edited**:
  - `title`, `userName`, `password`, `url`, `notes` (also `draft[.password]`), each a `Value(text:isProtected:)`;
  - `customFields`: add, rename, remove, change the value or the protection;
  - `tags`;
  - `expires` and `expiryTime`.
  - A file may repeat a key. The first field with a standard key is the standard field; later ones are listed as
    custom fields, as read.
- **Protection**:
  - a stored value keeps its own flag;
  - a value the entry does not have yet (a new entry, or a standard field the entry lacks) follows
    `Meta/MemoryProtection`. Absent: the password is protected and the others are not (G26);
  - a new custom field is protected only when the caller asks.
- **`hasChanges`**: true when `apply` would write something. That covers a field value, key or protection flag; a
  field removed or added; the tag list, compared as a set; the expiry flag or date. A value changed and then set back
  is no change. A standard field the entry lacks, left empty, is no change.
- **`validate()`**: returns `[EntryDraftIssue]` in field order, empty when the draft can be applied.
  - **Checked keys**: only keys the draft adds or renames. A copy of a stored field counts as added. Keys a file
    already repeats stay as read.
  - `emptyKey`: the key is empty or white space only.
  - `reservedKey`: the key is a standard key. Keys are case-sensitive, as in `Entry.field`.
  - `duplicateKey`: another field of the entry has the key (S2).
  - `expiryWithoutDate`: `expires` is on with no date.
  - `notText`: a protected value that is not UTF-8 is made plain without new text.
- **`apply(to: &database, now:)`**: returns whether it wrote anything.
  - **Errors**: it throws `EntryDraftError`, and the database is then unchanged:
    - `.invalid(issues)`;
    - `.entryChanged(uuid)`: the stored fields, tags or expiry differ from the draft's starting point, so another
      edit came first. The app makes a new draft;
    - `.edit(DatabaseEditError)`: the entry or group is gone, or the UUID is in use (a new draft applied twice).
  - **New entry**: LOT-014 `add`. The times are set to `now`: creation, modification, access, location.
  - **Existing entry**: it writes over the **current** stored entry, so edits made outside the draft since then are
    kept (icon, attachments, history removal, move). It writes nothing when nothing changed: no history item, no new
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

## Behaviour (part 2: app, outline for its own spec update)
- **Entry point** (decision `entry.edit_entry_point`, #167):
  - an **Edit** button in the navigation bar of the entry detail (SwiftUI `EditButton` or a `.primaryAction`
    "Edit"), then Done and Cancel, as in Apple Contacts and Passwords;
  - a tap on a field's value copies it (expiring, local-only clipboard); editing is reached only through the Edit
    button (decision `entry.tap_action`, #167);
  - a hidden value is revealed for 30 s by default, the toggle mode being a Settings choice. It is hidden again when
    the entry closes, the vault locks or closes, or the app leaves the foreground (decision `entry.reveal_default`,
    #167). The editor follows the same rule for its protected fields.
- **Editor**: the entry editor binds to an `EntryDraft`.
  - Done is enabled when `hasChanges` and `validate()` is empty; issues show next to their field.
  - Cancel with changes asks to discard them.
  - A new entry starts from `EntryDraft(newEntryIn:of:)`.
- **Generator**: a button next to the password field opens
  `GeneratorView(model: GeneratorModel(), purpose: .use { password in … })` in a sheet. "Use Password" sets
  `draft.password.text` (#97, comment of 2026-12-07 on #39).
- **Group editor**: name, notes, tags, through LOT-014 `update(_ group:now:)`. A group draft is added only if that
  screen needs more than these fields.
- **Outline ids**: `OutlineRow.id` becomes stable, kind + UUID, with a disambiguator when a file repeats a UUID. This
  keeps the expanded state on the right group once rows can be inserted or removed (note from the review of #118, on
  #39).
- **On `.entryChanged`**: the editor reloads the entry and says it changed. It never overwrites.

## Behaviour (part 3: save hand-off)
- **Path**: `apply` changes the in-memory `Database`. The app then saves it through LOT-041 (#40): verify, backup,
  coordinated replace, read back.
- **Until LOT-041 is merged**: the part 2 editor stays a draft PR; an edit that is not saved is never presented as
  saved.
- **Save failure**: the in-memory edit stays. The app says the file was not changed and offers to retry.

## Error behaviours
- **Draft of a missing entry**: `EntryDraft(editing:in:)` returns nil; the screen shows "Entry Not Available", as the
  detail does.
- **Invalid draft**: `apply` throws `.invalid`, with one issue per field. The database is unchanged.
- **Stale draft** (the entry's fields edited elsewhere first): `.entryChanged`, with nothing written.
- **Entry deleted, or group gone, before apply**: `.edit(.unknownEntry)` or `.edit(.unknownGroup)`.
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
- Key uniqueness is checked case-sensitively, as the model compares keys. Whether KeePass compares keys ignoring case
  is not documented; it is listed under Pending.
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
`EntryDraftTests`, `EntryDraftStaleTests`, `EntryDraftProtectionTests` (Swift Testing, Linux, 21 tests):
- **Draft of an entry**: its fields, customs, tags and expiry; no change; nil for an unknown UUID.
- **Round trip**: draft, apply, `KDBXDatabase.save`, open. The fields, order, protection, tags and expiry come back.
- **History and times**:
  - a snapshot, with the modification time set and the creation, access, usage count and location kept;
  - `HistoryMaxItems` applied across three edits.
- **No change**: no write, and also after a change set back; tags compared as a set; expiry off keeps the date.
- **Validation**:
  - empty, reserved and duplicate keys, and expiry without a date, with nothing applied;
  - keys repeated in the file stay as read;
  - a copied field is checked as a new one.
- **Stale drafts**: refused after another edit of the fields, also with `HistoryMaxItems` 0. Edits outside the draft
  (move, icon, history removal) are kept.
- **Gone**: a deleted entry gives `unknownEntry`; an unknown group for a new entry gives `unknownGroup`.
- **Protection**:
  - a new entry follows `MemoryProtection`, absent and set (G26);
  - a missing standard field takes it when filled;
  - toggles survive a save;
  - a non-UTF-8 protected value is kept byte for byte, and `notText` is returned when it is made plain.
- **New entry**: five standard fields, the default user name, times, tags, expiry; added once.
- **Preservation**: unknown elements and attributes (entry, field `Key` and `Value`), icon, colour, `QualityCheck`,
  auto-type, custom data, attachments and history, after a save.
- **Mutation pass**: 19 mutations of the rules, each failing at least one test:
  - protection default;
  - staleness check (removed, or comparing keys only);
  - writing over the draft's base instead of the current entry;
  - the no-change guard;
  - reuse of an unchanged value;
  - protection toggle;
  - key checks (unchanged keys checked, reserved check off);
  - expiry check;
  - ordered tag comparison;
  - default user name;
  - added standard fields (dropped, or plain);
  - removed field kept;
  - times dropped, and expiry not written;
  - `notText` off;
  - a copied field editing the stored one.

## Pending
- **Part 2**: the app editors (compile-check, then the Mac), with screenshots.
- **Part 3**: waits for LOT-041 (#40).
- **Case of custom keys**: whether KeePass refuses a key that differs from another only in case (black-box, LOT-015
  #24).
- **New entry defaults KeePass sets**: a generated password, the icon, auto-type (S2: "By default, KeePass generates a
  password for a new entry"). Here the password starts empty and the generator is one tap away (part 2). A decision
  is needed if the owner wants a generated password by default.

## Lessons
