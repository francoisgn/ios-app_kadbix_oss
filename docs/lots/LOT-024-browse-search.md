# LOT-024: Browse and search

- **Module / layer:** engine (search rules) + app (search field, results)
- **Model:** Opus 5.5 (kadbix.mac.opus) → Fable 5.2 (adversarial review)
- **Difficulty:** hard (`difficulty: hard`), split into three parts
- **Issue:** #33  ·  **Depends on:** #32 (unlock: merged; only an owner question remains open)

## Summary
As a user with a large vault, I type a few letters and find the entry without opening groups one by one. Parts:
1. **Search** (this part): a search field on the vault screen, results with their group path.
2. Adaptive root: `NavigationSplitView` on iPad and in wide windows, iPad windows.
3. iPhone Duo fold handoff; strength and reuse badges, filters and sort (#99, owner intent 2026-12-06).

## Sources
- KDBX XSD, `TGroup/EnableSearching` (an inheritable setting; "null" = as the parent): the engine reads it as
  `InheritableSetting` (`Database.swift`). Its meaning, whether a group's entries are searched, is the element's
  name; no further rule is published. Kadbix's reading: below.
- One-time-password field names: docs/specs/KDBX-NOTES.md G11 and docs/specs/README.md §TOTP.
- SwiftUI `searchable(text:prompt:)` and `ContentUnavailableView.search(text:)` (iOS 17+, SDK
  `SwiftUI.swiftinterface`, Xcode 27.2).

## Behaviour
- **Query**: split on white space; every term must appear (AND), each in any searched value, ignoring case and
  accents. Values and terms are folded alike (`String.folding(options: [.caseInsensitive, .diacriticInsensitive],
  locale: nil)`, then canonical composition, then every remaining nonspacing mark (Unicode general category Mn)
  dropped, Foundation and the Swift standard library; ASCII values only have their letters lowered, the same result,
  checked byte for byte) and compared as UTF-8. The folding alone keeps Arabic harakat, Hebrew niqqud, Thai tone
  marks and the Devanagari nukta, which `range(of:options: .diacriticInsensitive)` ignores: dropping Mn keeps that
  behaviour, and also matches the precomposed nukta letters (U+0958…) that Foundation's search did not. An empty or
  blank query shows the normal listing.
- **Search field**: no autocorrection, no autocapitalisation: a query may be a fragment of what the vault holds, and
  is neither learned nor reshaped by the keyboard.
- **Searched**: values of plain string fields (Title, UserName, URL, Notes, custom fields) and each of the entry's tags
  (`Entry.tagList`); a term never spans two values or two tags.
- **Cost** (docs/PERFORMANCE.md, ≤ 16 ms per keystroke for 5 000 entries): each entry's searched values are folded once,
  when the vault's outline is built (`EntrySearch.Text`, held by the outline's row, dropped when the vault locks); a
  keystroke folds the query and scans those bytes.
- **Never searched** (AGENTS.md §3.8: typing a secret must not reveal which entry holds it): the Password field, even
  stored unprotected; every protected value; the one-time-password fields (`otp`, `TOTP Seed`, `TOTP Settings`,
  `TimeOtp-*`, `HmacOtp-*`; one list in the engine, `EntryField.isOneTimePassword`, also used by the entry detail);
  field names; history items.
- **Where**: every group, depth first, in document order. A group whose `EnableSearching` resolves to false
  (inherited from its parent; absent = inherit, root = true) contributes no entries; its subgroups use their own
  resolved value. The recycle bin (the group `Meta.RecycleBinUUID` names, wherever it sits, even inside a subgroup) and
  everything in it is never searched (a soft delete is out of the way).
- **Results**: title ("Untitled" when empty) and the path of group names below the root (`Mail › Work`); a tap
  opens the entry detail (LOT-025). No result: the system's "No Results for …" view. A result's identity is the
  entry's UUID and its occurrence among the searchable entries with that UUID (a malformed file may repeat one): the
  same from one keystroke to the next, so the list keeps its rows. Known limit (malformed files only): the route to
  the entry detail is by UUID, as in the listing, so two entries sharing a UUID both open the first one.
- The query lives in the screen's state only: never stored, cleared when the vault locks (the screen goes away).

## Intended differences
- Protected custom fields are not searched, unlike some desktop clients that search all strings. Kadbix keeps secrets
  out of search on a phone (shoulder surfing, screenshots of results).

## Data and compatibility
None (nothing persisted).

## Tests
- KDBXKit `EntrySearchTests` (Linux and macOS): each searched field, case and accents, all terms, tags one by one,
  values kept apart, the folded text answering like the entry (a decomposed accent included), nonspacing marks in
  Arabic, Hebrew, Thai and Devanagari both ways, Hangul syllable against conjoining jamo (fails without the canonical
  composition), history never searched, the ASCII shortcut against Foundation's folding, secrets never found (password stored plain or protected, protected custom field, `otp`
  URI, `TimeOtp-*`), blank query, field names, the one-time-password key list, `EnableSearching` resolution. Mutation:
  searching the raw `tags` string fails the tag test.
- KDBXKit `EntrySearchBenchmark` (opt-in, docs/PERFORMANCE.md): 5 000 synthetic entries, ASCII and with accented
  text in every value, budget asserted, numbers recorded there.
- App `OutlineSearchTests`: document order and paths, disabled groups and inheritance (with a subgroup turning it back
  on), the recycle bin at the root and inside a subgroup, stable result identity (repeated UUIDs included), empty
  query. Mutation: ignoring `EnableSearching` fails two tests.
- App `EntryDetailTests`: `HmacOtp-*` and `TOTP Settings` are hidden too (one-time-password list of the engine).
- By hand on the iPhone: type in the search field of an open vault, open a result, lock and reopen (query gone).

## Pending
- Parts 2 and 3 (above).

## Lessons
None yet.
