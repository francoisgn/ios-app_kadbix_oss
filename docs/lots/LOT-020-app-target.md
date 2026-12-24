# LOT-020: App target

- **Module / layer:** app (+ CI)
- **Model:** kadbix.mac.opus (author, Mac session) → another model for the adversarial review
- **Difficulty:** medium
- **Issue:** #29  ·  **Depends on:** LOT-010 (#19, merged)

## Summary
As a cloud agent writing an app lot, I need an app target that exists, builds and is tested by CI, so that M3 lots
add Swift files without touching the project file. As a user, the first build opens a `.kdbx` from Files with its
password and lists its groups and entry titles.

## Sources
- ADR 0005 (project file: folder-synchronized groups, local package, one shared scheme, unsigned CI).
- ADR 0008 (shared views without iOS-only APIs outside `#if os(iOS)`; one app target ready for a macOS destination).
- ADR 0004 (storage through the Files app: `fileImporter`, security-scoped URLs).
- AutoFill extension point, principal class and entitlement: Xcode 27.2 template
  `Platforms/iPhoneOS.platform/Developer/Library/Xcode/Templates/Project Templates/iOS/Application Extension/AutoFill Credential Provider Extension.xctemplate`
  (`NSExtensionPointIdentifier` `com.apple.authentication-services-credential-provider-ui`, entitlement
  `com.apple.developer.authentication-services.autofill-credential-provider`).
- Lesson K1 (explicit limits before deriving: Argon2 memory ceiling).

## Behaviour
- `App/Kadbix.xcodeproj`: targets `Kadbix` (SwiftUI app, iOS/iPadOS 26.0, iPhone + iPad), `KadbixTests` (Swift
  Testing, hosted by the app), `AutoFill` (credential provider extension; placeholder that cancels every
  request, embedded at first, left out of the app since #184: docs/DECISIONS.md `app.autofill_beta`). Folder-synchronized groups `App/Kadbix/`, `App/KadbixTests/`, `App/AutoFill/` (`Info.plist` and the
  entitlements excluded from the extension's resources). Local package `../Packages/KDBXKit`. Shared scheme `Kadbix`;
  scheme auto-creation off.
- Settings: `App/Config/Kadbix.xcconfig` (bundle id `KADBIX_BUNDLE_ID`, extension `.AutoFill`, tests `.tests`) includes
  the optional, git-ignored `App/Config/Local.xcconfig` (team, fork bundle id). Automatic signing; no team, profile or
  certificate committed. Swift 6 language mode, warnings as errors in the app targets.
- `DatabaseOpener`: `KDBXDatabase.open` with explicit `KDBXOpenOptions`: Argon2 ceiling = device memory / 4, capped at
  the KDBX maximum; decompressed payload ≤ 512 MiB; XML depth 256; cancellation through `Task.isCancelled`. Engine
  errors map to one user message each (wrong password, not a database, unsupported, KDF memory above the limit,
  too large for the app's limits, damaged, unreadable; cancelled is never shown: the user's lock is).
- `UnlockModel`: file chosen → locked → opening (off the main actor; "Cancel" or another file stops it) → opened
  outline or failure; a result that arrives after a lock is dropped. The password field is cleared once used. The
  opener is injected (tests). The outline holds names and titles only, no secret.
- Views (`RootView`, `UnlockView`, `DatabaseOutlineView`): `NavigationStack`, `ContentUnavailableView`,
  `.glassProminent` for the one primary action; no iOS-only API.

## Intended differences
None (first app lot).

## Data and compatibility
None persisted. The bundle identifier is `app.kadbix` (owner decision 2026-12-03, docs/DECISIONS.md `app.bundle_id`); it was a placeholder until the owner decided
(see Pending).

## Tests
`App/KadbixTests/DatabaseOpenerTests.swift`: a pykeepass KDBX 4.0 fixture opens through `DatabaseOpener` to the group
tree and titles of `Fixtures/vectors/xml-model.json`; wrong password; not a database; Argon2 memory above the
ceiling refused (K1); the limits; cancellation; 35 engine errors → their message (the mapping,
`DatabaseOpenError+KDBXError.swift`, switches over every engine error case with no `default`: the compiler checks it).
`App/KadbixTests/UnlockModelTests.swift` (injected opener): password handed over and cleared, failure shown, a lock
during an open cancels it and its late result is dropped, so does choosing another file, unlock guards, the default opener on a real file and a
missing one. Expected values and the password come from the engine's vector files, read in place (`#filePath`:
simulator only). Seen red: K1 mapping and ceiling removed (`memoryCeiling`, `explicitLimits`); stale-write guard,
password clearing and the payload-limit mapping removed (`lockCancels`, `unlockClearsPassword`, `mapping`);
`lock()` removed from `choose` (`chooseCancels`).
By hand: the app launched on iPhone 17 and iPad Air 11-inch (M4) simulators, light and dark (`simctl` screenshots
of the launch screen). The unlock and opened screens were **not** reached through the file picker (no UI automation
tool on the Mac): their PR images are the real views rendered in the app's window with the fixture's outline,
without the navigation toolbar. The picker → unlock → list flow is to check by hand on a device or with UI tests.

## Pending
- Bundle identifier and App Store name: owner (Decision needed on #29).
- Argon2 ceiling share (1/4 of device memory) is a judgement, not an Apple figure: to measure on devices (LOT on
  performance, `docs/PERFORMANCE.md`).
- macOS destination (ADR 0008): M7, LOT-070.

## Lessons
- A hand-written `project.pbxproj` (objectVersion 77) with synchronized groups builds first time; keep IDs readable
  and ordered so reviews can follow them.
