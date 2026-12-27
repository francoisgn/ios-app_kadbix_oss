# LOT-024: Browse and search

- **Module / layer:** engine (search rules) + app (search field, results)
- **Model:** part 1: Claude Opus 5.5 (kadbix.mac.opus, PR #149, never merged), then Claude Opus 5.6
  (kadbix.cloud.lot.024, the PR that replaces it) → Fable (adversarial review)
- **Difficulty:** hard (`difficulty: hard`), split into three parts
- **Issue:** #33, with #164  ·  **Depends on:** #32 (unlock, merged)

## Summary
As a user with a large vault, I type a few letters and find the entry without opening groups one by one. Parts:
1. **Search** (this part): a search field on the vault screen, results with their group path.
2. Adaptive root: `NavigationSplitView` on iPad and in wide windows, iPad windows.
3. iPhone Duo fold handoff; strength and reuse badges, filters and sort (#99, owner intent 2026-12-06).

## Sources
- KDBX XSD, `TGroup/EnableSearching` (an inheritable setting; "null" = as the parent): the engine reads it as
  `InheritableSetting` (`Database.swift`). Its meaning, whether a group's entries are searched, is the element's
  name; no further rule is published. Kadbix's reading: below.
- One-time-password field names: docs/specs/KDBX-NOTES.md G11 and docs/specs/README.md §TOTP. Key URI: Google's Key Uri
  Format, already read by the engine's `OTPConfiguration`.
- SwiftUI `searchable(text:prompt:)` and `ContentUnavailableView.search(text:)` (iOS 17+, SDK
  `SwiftUI.swiftinterface`, Xcode 27.2).

## Behaviour
- **Query**: split on white space; every term must appear (AND), each in any searched value, ignoring case and
  accents. Values and terms are folded alike (`String.folding(options: [.caseInsensitive, .diacriticInsensitive],
  locale: nil)`, then canonical composition, then every remaining nonspacing mark, Unicode general category Mn,
  dropped; ASCII values only have their letters lowered, the same result, checked byte for byte) and compared as UTF-8.
  The folding alone keeps Arabic harakat, Hebrew niqqud, Thai tone marks and the Devanagari nukta, which
  `range(of:options: .diacriticInsensitive)` ignores: dropping Mn keeps that behaviour, and also matches the precomposed
  nukta letters (U+0958…) that Foundation's search did not.
- **Empty query**: nothing typed, only white space, or only marks that fold to nothing (#164): the normal listing. A term
  that folds to nothing beside a real one is dropped.
- **Search field**: no autocorrection, no autocapitalisation: a query may be a fragment of what the vault holds. What a
  keyboard keeps of it is not known (no Apple source found). The system places the field for the window's size.
- **Searched**: values of plain string fields (Title, UserName, URL, Notes, custom fields) and each of the entry's tags
  (`Entry.tagList`); a term never spans two values or two tags.
- **Never searched** (AGENTS.md §3.8: typing a secret must not reveal which entry holds it): the Password field, even
  stored unprotected; every protected value; the one-time-password fields (one list in the engine,
  `EntryField.isOneTimePassword`, also used by the entry screen), stored protected or not; a value that holds a Key URI
  (`otpauth://…`) anywhere, percent-encoded or an authenticator's export (`otpauth-migration://…`) included, under any
  field name, and the tags when they hold one; field names; history items. The whole value is left out, the rest of a note
  included: where a pasted URI ends is not certain (an unencoded space, a line break). The sign is `otpauth` followed by
  `:`, `%` or `-migration`: a seed written without it (a bare `secret=…`) cannot be told from other text.
- **Where**: every group, depth first, in document order. A group whose `EnableSearching` resolves to false
  (inherited from its parent; absent = inherit, root = true) contributes no entries; its subgroups use their own
  resolved value. The recycle bin and everything in it is never searched. A bin that is turned off is listed as an
  ordinary group (#300), so it is searched as one; its results offer Restore.
- **Results**: title ("Untitled" when empty) and the names of the groups below the root (`Mail › Work`; VoiceOver reads
  them without the sign). A row is the list's row: a tap opens the entry, the menu and the swipe hold Move and Delete.
  "Not Saved" stays on top. No result: the system's "No Results for …" view. A result's identity is the entry's UUID and
  its occurrence among the searchable entries with that UUID: the same from one keystroke to the next.
- **After an edit, a delete, a move or a restore**: the results are those of the vault as it is now, the query stays. An
  edit that keeps every title leaves the outline equal, so observers of the outline are not told: the results also read
  `UnlockModel.revision`, as the entry screen does.
- **The query goes with the vault's screen**: never stored, cleared in the lock itself (Lock, auto-lock, device lock,
  another vault) and on the way back to My Vaults, where the vault stays unlocked. A field that goes away can still hand
  over the word being composed: with no open vault on screen it is refused. A back refused by unsaved changes keeps it.
- **App switcher**: the privacy cover is a window above the app's, the field and the results included; nothing to add.
- **Cost** (docs/PERFORMANCE.md, ≤ 16 ms per keystroke for 5 000 entries): each entry's searched values are folded once
  per outline (`EntrySearch.Text`, held by the outline's row, dropped when the vault locks), so at open and after each
  edit; not for the bin nor for groups with searching off; a keystroke folds the query and scans those bytes.

## Intended differences
- Protected custom fields are not searched, unlike some desktop clients that search all strings. Kadbix keeps secrets
  out of search on a phone (shoulder surfing, screenshots of results). A title or a note stored
  protected is left out for the same reason, value by value: `MemoryProtection` only sets what new values start with.

## Known limits
- Groups expanded in the list are closed again after a search: the results take the list's place.
- Malformed files only: the route to an entry is by UUID, as in the list, so two entries sharing one both open the first.

## Data and compatibility
None (nothing persisted).

## Tests
- KDBXKit `EntrySearchTests` (Linux and macOS): each searched field, case and accents, all terms, tags one by one, values
  kept apart, the folded text answering like the entry, nonspacing marks in four scripts, canonical equivalence, history,
  the ASCII shortcut against Foundation's folding, secrets (password, protected field, every seed field stored plain and
  protected, a Key URI anywhere), `TimeOtp-Note` searched, marks alone and beside a word (#164), field names,
  `EnableSearching`.
- KDBXKit `EntrySearchBenchmark` (opt-in, docs/PERFORMANCE.md): 5 000 synthetic entries, ASCII and with accented
  text in every value, budget asserted, numbers recorded there.
- App `OutlineSearchTests`: order and paths, disabled groups and inheritance, the bin at the root, inside a subgroup and
  turned off, stable result identity, empty queries.
- App `SearchModelTests`: results after an edit that changes the title, one that does not, a new password, a delete, a
  restore and a move; the query cleared by every lock and by going back, a late word refused; kept by a refused back; on
  the real screen, the field's keyboard traits and its end on lock.

## Pending
- Not checked yet, by hand on a simulator or a device: the field and the results on iPhone and iPad (light, dark, largest
  text) with their screenshots, the keyboard with the field active, an alert asked for meanwhile, VoiceOver on a result.
- Whether a locked vault's screen, the search field's included, leaves memory: #380.
- Parts 2 and 3 (above), on #33.

## Lessons
None yet.
