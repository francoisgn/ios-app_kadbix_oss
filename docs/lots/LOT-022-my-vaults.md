# LOT-022: My Vaults (Mes coffres), the home screen

- **Module / layer:** app (storage)
- **Model:** kadbix.mac.opus (author, Mac session) → another model for the adversarial review
- **Difficulty:** medium
- **Issue:** #31  ·  **Depends on:** LOT-020, LOT-021 (merged)

## Summary
The app opens on "My Vaults" / « Mes coffres » (docs/DECISIONS.md `ui.home`, `ui.terminology`): the vaults opened
before, pinned ones on top, each with its place, dates, size and whether it can be opened now, so a vault reopens in
one tap without going through Files.

## Sources
- Apple, "Providing access to directories" (UIKit): on iOS a bookmark of a security-scoped URL is made with
  `.minimalBookmark` while access is held, resolves with `URL(resolvingBookmarkData:bookmarkDataIsStale:)`, and a
  stale one is made again (read 2026-12-03 from developer.apple.com's documentation JSON).
- Foundation resource keys: `isUbiquitousItemKey`, `ubiquitousItemDownloadingStatusKey` (current, downloaded,
  notDownloaded), `contentModificationDateKey`, `fileSizeKey`, `localizedNameKey`; `checkResourceIsReachable()`.
- Owner decisions: `ui.home`, `ui.terminology`, `l10n.languages`, `brand.colors`; intent and list display on #31.

## Behaviour
- `VaultLibrary` (model): one row per file (its path when bookmarked; reopening updates bookmark, place, dates, size,
  iCloud flag); pinned section in its own order; others by last opened (default), name, last modified or size, ties by
  name; hide (kept, not shown) vs remove; "show hidden".
- `VaultLibraryStore`: JSON in Application Support, atomic, complete file protection; tolerant decoding (missing and
  unknown fields, unknown sort, rows without identity dropped); a damaged file is kept aside and the list starts empty.
  No secret stored.
- `VaultProbe`: bookmark and description of a picked file; check of a stored bookmark → available / in iCloud (not
  downloaded) / unreachable (not found, no permission, timed out after 10 s, even when provider calls block: the work
  runs on Dispatch, off the cooperative pool, the timer on its own serial queue, and a bookmark already blocked is not
  probed again); opening resolves bookmarks within the same bound; never downloads the file.
- `VaultsModel`: saves on every change (never over a saved list it could not read: it reads it again first and merges);
  records a vault once it opens, on the row the open started from, and then its key file: both bookmarks are asked for off the
  main actor, within 10 s each, and again when the app comes back if there was no answer; the vault can be used and locked
  meanwhile, and an answer about a vault that was locked, removed or replaced is dropped (#399); checks one or all (four at a time; pull to refresh;
  all on launch); a check that ends after a removal records nothing.
- `VaultSession`: navigation rules (which row an open updates, "Locate…" re-points a row, a cancelled picker is inert,
  leaving a vault keeps it unlocked on its row since #253, `ui.vault_back`: LOT-023 §Leaving a vault).
- Screens: `MyVaultsView` (toolbar "Open Vault" and sort menu with "Show Hidden Vaults", swipe and context menus:
  check, pin/unpin, hide/show, locate, remove; tap on an unreachable vault = "Locate…"), `VaultScreen` (unlock, then
  outline, "Lock"). "Locate…" replaces the moved vault by the picked file once it opens.
- Strings in English and French (`Localizable.xcstrings`), the word "vault" / « coffre » everywhere except where the
  file format is named; brand yellow tint (`AccentColor`), black label on the primary action.

## Intended differences
Row fields are fixed (no per-field configuration): the owner's layout reference offered it; deferred until use asks
(#31, #86). "Offline" is shown as "in iCloud, not downloaded": telling a network outage from a provider outage needs
a network monitor, not in v1.

## Data and compatibility
New persisted file `vaults.json` (version 1). Every field optional on read; later versions add fields with defaults.

## Tests
`VaultLibraryTests` (12), `VaultProbeTests` (5, real files and a blocking call), `VaultsModelTests` (6, temporary store
and files, an injected probe), `VaultSessionTests` (Locate, cancelled Locate, superseded open; leaving: `VaultBackTests`, #253), `LocalizationTests`
(3: every entry translated, French resolved in the built app, every literal UI string of the screens in the catalog),
plus the design-system rules over the new screen. Seen red: dedupe, pin order, unknown sort,
French catalog entry removed; the symbol rule caught an indirection in the row.
By hand (simulator): screenshots of `MyVaultsView` with real temporary files (pinned, sorted, one deleted file →
warning), French and English, light and dark, iPhone 17 and iPad Air.

## Pending
- Read-only indicator on the row: Kadbix has no read-only mode yet (it comes with the unlock options, LOT-023 #32).
- iPhone Duo folded/unfolded behaviour and the fold handoff: LOT-024 #33 (today's screen renders on the Duo simulator,
  screenshot in the PR).
- On a device (needs the owner's Apple ID in Xcode, then the authorised provisioning): Files picker → unlock → list
  with iCloud Drive and a third-party provider, the place shown for each provider, stale bookmarks after a move.
- Face ID opt-in per vault (LOT-023 #32), key files in the unlock form (LOT-023).

## Lessons
- `xcodebuild test -testLanguage fr -testRegion FR` gives French screenshots and tests without changing the simulator.
- Dates as ISO 8601 lose sub-second precision: a persisted model compared for equality needs the exact encoding.
