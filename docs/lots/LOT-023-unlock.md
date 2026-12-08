# LOT-023: Unlock (password, key file, Face ID / Touch ID, auto-lock, app-switcher privacy)

- **Module / layer:** app
- **Model:** Claude Opus 5.5 (kadbix.mac.opus) → Fable 5.2
- **Difficulty:** hard, split into three PRs (below)
- **Issue:** #32  ·  **Depends on:** LOT-022 #31 (closed); M1 #4 (still open for #21 and #79, neither used here)

## Summary
An open vault never shows in the app switcher and locks by itself. Then: unlock with a key file, and with Face ID /
Touch ID once the user opts in (`docs/DECISIONS.md` security.biometrics).

| Part | Content | PR |
|---|---|---|
| 1 | App-switcher cover, auto-lock (background delay, device lock) | #105 (merged) |
| 2 | Key file: picked in Files, remembered per vault as a bookmark | #106 |
| 3 | Face ID / Touch ID through the Keychain (`.biometryCurrentSet`), offered after the first unlock | next |

## Sources
- `ScenePhase` (SwiftUI): `.active` "The scene is in the foreground and interactive"; `.inactive` "The scene is in
  the foreground but should pause its work"; `.background` "The scene isn't currently visible in the UI" (read
  2026-12-07).
- `UIApplication.protectedDataWillBecomeUnavailableNotification` (UIKit): posted shortly before protected files
  become unavailable, that is when the device locks with a passcode set (read 2026-12-07).
- `ContinuousClock` (Swift standard library): "a clock that measures time that always increments and does not stop
  incrementing while the system is asleep" (read 2026-12-07): the time away cannot be shortened by changing the date.
- `UIApplication.beginBackgroundTask(withName:expirationHandler:)` (UIKit): "Marks the start of a task that should
  continue if the app enters the background" (read 2026-12-07).
- `UIWindow.windowLevel` (UIKit): windows are ordered by level; the cover uses `.alert + 1`, above sheets and alerts.
- The snapshot the system shows in the app switcher is taken after the scene leaves `active`: verified on the
  iPhone 17 simulator (iOS 27.2), `Library/SplashBoard/Snapshots/sceneID:*` read after launching Safari
  (`docs/assets/screenshots/lot-023/`).

## Behaviour
- **Cover**: whenever the scene is not active, a window holding `PrivacyCoverView` (the app logo, `KadbixLogo`, and its name; #111) lies above every
  window of that scene, sheets included; removed when the scene is active again. One per scene (iPad windows).
- **Auto-lock** (`AutoLock`, monotonic `ContinuousClock`): the clock starts when the scene first enters the
  background; coming back after the delay or more locks (`UnlockModel.lock()`: the vault closes, an open in progress
  is cancelled, a typed password is cleared). `inactive` alone (app switcher, Control Center, a system alert) never
  locks; coming back resets the clock. Delay 0 locks on entering the background.
- **Device lock**: `protectedDataWillBecomeUnavailable` locks the vault, but only while the app still runs. A
  suspended app receives no notification, so while a vault is open the app holds a short background task after
  leaving (`GraceRule`, `BackgroundGrace`), ended on return, on the device lock, when the system expires it, or when
  its owner goes away (iPad window closed). A device locked after the task expired, before the delay, leaves the
  vault open until the delay passes. **Not verified yet**: the notification never fires on the
  simulator; to confirm on a device (needs the Apple ID in Xcode, see #32). Without a passcode there is no device-lock
  notification: only the delay applies.
- **Known limit**: a vault left in the background past the delay stays decrypted in memory until the app comes back
  (then locks before showing anything) or the system ends the process; the background task lasts less than the
  default delay. A lock inside the background task's time is part 3's question (Face ID makes an immediate lock cheap).
- Defaults (provisional, owner question on #32): 60 s in the background; device lock immediate.

### Part 2: key file
- The unlock screen has a "Key File" section: "Choose Key File…" opens the app's one file picker
  (`VaultSession.importTarget = .keyFile`); once chosen, its name and "Remove Key File". A new choice clears a failure.
- The opener reads the key file with its security scope (`KeyFile(contentsOf:)`, engine) and builds the composite key
  with it. A key file that cannot be read → `keyFileUnreadable`; empty, too large or malformed → `keyFileInvalid`, each
  with its own message; the wrong-key message now says "password or key file".
- An empty password field with a key file is ambiguous (no password, or an empty one: two different composite keys,
  lesson K11): "no password" is tried first, then the empty password. A wrong key costs two derivations only then.
- Once a vault opens, the key file it opened with is remembered on its row as a bookmark (`keyFileBookmark`, its
  location, never its content); opened without one, the old one is forgotten; a bookmark that cannot be made keeps
  the old one. It is offered again on every way back to that row: a tap on the row, "Locate…" on it, "Open Vault" on
  the same file. It is resolved after the unlock screen shows (a hung provider never holds the screen up), and used
  only if the user has not chosen or removed one meanwhile, the same vault is still on screen, and no unlock runs or
  opened (after a failed unlock it is still offered and clears the failure; one that lands while an unlock runs is
  held and offered if that unlock fails or is cancelled). One that no longer resolves is said on
  the screen until the vault opens; a provider that times out says nothing (slow is not missing). A new lookup
  cancels the pending one.

## Intended differences
None.

## Data and compatibility
Part 1: none. Part 2: `VaultRecord.keyFileBookmark`, optional; absent in documents written before it (read as no key
file), tolerant decoding like every field of the store (CONVENTIONS.md §Persistence).

## Tests
`AutoLockTests` (11): background delay, a second background keeps the start, inactive never locks, return resets,
delay 0, cover rule, the cover window (shown above `.alert` while not active, gone when active, nothing without a
scene), the session locking an opened vault, an open in progress and a typed password, the background-task rule
(`GraceRule`) and its lifecycle (end, owner released, system expiry, never ended twice; fake UIKit calls). Seen red:
wiring removed from the session; first-background guard removed; reset on return removed; `isolated deinit` removed. By hand (simulator): snapshot after leaving the app shows the cover in light and dark. On a device:
the device-lock notification, and the cover above an open sheet.

`KeyFileUnlockTests` (part 2, 11) and `KeyFileLookupTests` (7): password + key file (pykeepass), and the two KeePassXC 2.7.10 vaults with a key file
and no password or an empty password (`keepassxc-2.7.10/kdbx-keyfile-{only,emptypw}.*`) open; the attempts rule; the
default opener's key-file errors; the model carrying the key file (and never showing the password in description,
debug description or `dump`); a cancelled key-file picker; no change while opening; the session remembering,
offering it through a row tap, "Locate…" and "Open Vault", saying when it is gone, and forgetting it; persistence.
Seen red: the attempts rule reduced to what was typed; the second attempt removed; the picker target not reset; the
opening guard removed; the lookup removed from `picked`; the lookup's cancellation, its guard, the user-choice flag,
the bookmark-failure guard, the notice reset and the held key file each removed (gated resolver tests). The vault check
(`fileURL == vault`) and the task's `isCancelled` check overlap: each is covered with the other present, not alone; the session no longer remembering; the store dropping the
field.
Screenshots: `docs/assets/screenshots/lot-023/unlock-keyfile-*`.

## Pending
- Owner: auto-lock delay and idle lock in the foreground (#32 comment); the delay becomes a setting with #103/#87.
- Part 3 (Face ID / Touch ID).

## Lessons
