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
| 3 | Face ID / Touch ID through the Keychain (`.biometryCurrentSet`), offered after the first unlock | `lot/unlock-biometrics` |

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
- **Unsaved changes**: saved when the app leaves the screen, and when the vault locks by itself, without keeping it open
  for that (`storage.save_on_leaving`, `security.autolock_unsaved`; LOT-041).
- **Known limit**: the lock is decided when the app comes back (`AutoLock.handle(.active)`); nothing locks the vault
  while the app is away. A vault left in the background past the delay stays decrypted in memory until the app comes
  back (then locks before showing anything) or the system ends the process. With the 30 s delay, the delay can now
  pass while the background task (`BackgroundGrace`) still keeps the app running, so a timer could lock it in the
  background then; this is not done. How long the system lets that task run is not stated in the source
  `BackgroundGrace` cites (`beginBackgroundTask`, UIKit): to measure on a device before relying on it.
- Delays (owner decision 2026-12-09, #32, `security.autolock_delay`): 30 s in the background when Face ID / Touch ID can reopen the vault (password stored and biometry available), 60 s when it needs the password; device lock immediate. In the app: next section.

### Locking when nobody uses the app (#331, docs/DECISIONS.md `security.idle_lock`)
- 5 minutes without a touch or a key lock the vault (`IdleLock`), as when it locks by itself: unsaved changes are saved, an
  editor whose Done was not tapped is dropped and the unlock screen says so, and whatever is on screen (a sheet, a question, a
  message, a shown value) goes. This is what locks an iPad window moved aside by the Home gesture, or left beside another
  app: the system tells the app nothing there (measured on #331).
- One clock per window, for each window has its own vault. What starts the 5 minutes again: a touch, a hardware key, the
  pointer (its wheel, its moves), sheets and alerts included; text that changes (the system keyboard, dictation and AutoFill are outside
  the app), the element VoiceOver or Switch Control moves to, the file picker opened or closed, a vault that opens, and the
  return from the background. Not a timer, a save, another app, nor the end of a call or of a system alert.
- Choices no decision covers (agent's, to confirm):
  - A save under way does not hold the lock back: the save goes on, and the unlock screen says how it ends.
  - Nor does an open file picker, whose touches the app cannot see: it stays up, over a locked vault.
  - Nor does a video call beside the app or over it: that is not using Kadbix.
  - Nor does a question or a message that waits. Only the message of a save that failed stays, as after any lock.
  - A password typed on the unlock screen and left there is cleared too. An opening under way is not stopped; once open, the
    vault has its 5 minutes.
- **Known limits**: reading for 5 minutes without touching anything locks, without a warning. A move of the VoiceOver cursor
  counts even when the system made it. A password in the generator opened from My Vaults belongs to no vault and stays.

### Leaving a vault (#253, docs/DECISIONS.md `ui.vault_back`)
- Back at the vault's root returns to My Vaults and **does not lock**: the row says "Unlocked", has a Lock button, and a
  tap on it shows the vault again without a password, even when its file is out of reach (the vault is in memory). It
  lists the unlocked vault even when that vault is hidden. Back from the unlock screen, or while the vault opens, locks
  and forgets it as before.
- What locks: Lock (asks first with unsaved changes), auto-lock and the device lock (both also on My Vaults), opening
  another vault (a row, "Open Vault", "Locate…"), and removing the unlocked vault from the list, since nothing would
  then show that it is open.
- "Open Vault" on the unlocked vault's own file (same path) shows it again without a password, like its row. "Locate…"
  always reopens, and a file elsewhere with the same name is another vault. The row and "Open Vault" show the vault
  in memory, even if its file was replaced on disk since: the next save finds the conflict (LOT-041).
- With unsaved changes the vault cannot be left: the back button is greyed, and a tap on it or its edge swipe shows an
  alert. It says what is true at that moment (`VaultSession.LeaveRefusal`): tap Save first; or the save is under way, back
  is free once it is done; or saving cannot work now (a conflict, a missing file, KDBX 3.1), so copy by hand, then Lock.
  Once a save lands, the one of leaving the app included, back is free and the vault stays unlocked. Back never starts a
  save itself. Every other route that would replace or lock the vault is refused with the same alert
  (`VaultSession.refusedForUnsavedChanges`); none is normally reachable then. So a vault left unlocked on My Vaults has
  nothing to save, and every lock of it is the session's own (`lockOpenVault`), as in the vault.
- If something still pops to My Vaults, the vault comes back in a new navigation stack built from the path
  (`VaultSession.stackID`): the old one is still in its pop, and on iOS 26.5 UIKit drops an update made then, which left
  the screen on My Vaults for good. The cost: what SwiftUI alone keeps starts again (the scroll position of My Vaults and of
  the vault's list, its open groups). An editor's sheet comes back with its draft. The alert of a failed save, the message
  of a restore and the group picker are kept too; on iOS 26 the picker is not always shown again (#329).
- On iOS 26.5 SwiftUI drops an alert asked for while another one comes or goes. The alert of a refused back, the question of
  Lock and the message of a restore are then asked for again until they are on screen (`askAgain`).
- One session, so one unlocked vault, **per window**: two iPad windows can each have a vault unlocked, and one does not
  show the other's as unlocked (to decide: #278).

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

### Part 3: Face ID / Touch ID (docs/DECISIONS.md security.biometrics)
- After a vault opens with a typed password (not empty), and only if biometry is available and the vault was never
  asked: one alert, "Use Face ID to unlock this vault next time?". "Use Face ID" stores the password in the Keychain;
  "Not Now" stores nothing and records the refusal; leaving the vault without answering stores nothing and asks again
  after the next unlock. The password waits in memory only until then (`UnlockModel.takeBiometricCandidate`).
- Keychain item: generic password, service `app.kadbix.biometric-unlock`, account = the vault's row id, access
  control `kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly` + `.biometryCurrentSet` (`KeychainBiometricStore`).
  Sources, iOS 27.2 SDK headers: `SecAccessControl.h` ("When fingers are added or removed, the item is invalidated.
  When Face ID is re-enrolled this item is invalidated."), `SecItem.h` (never migrates to a new device; "Disabling the
  device passcode will cause all previously protected items to be deleted"; `kSecUseAuthenticationContext`),
  `LAContext.h` (`NSFaceIDUsageDescription` required; `biometryType`).
- Unlock: a tap on the row of an enabled vault asks for Face ID at once; "Unlock with Face ID" stays on the screen to
  try again; cancelled, the password field is there. Through the picker ("Open Vault" on a listed file), the button
  only (no prompt the user did not ask for). The stored password never shows in the field.
- Item gone (re-enrolled, passcode removed): the screen says biometric unlock was reset; the vault is asked about
  again after its next unlock with the password.
- A typed password that opens an enabled vault replaces the stored one (changed on another device).
- My Vaults, row menu: "Stop Using Face ID" (deletes the item, records the refusal) or "Offer Face ID Next Time".
  Removing a vault from the list deletes its item.
- `NSFaceIDUsageDescription` in the generated Info.plist, EN and FR (`InfoPlist.xcstrings`).
- A remembered key file is resolved before a Face ID unlock runs; an answer that arrives for a vault no longer on
  screen is dropped (the read is also cancelled when the vault is left or locked: the two guards overlap).
- A lock (auto-lock, device lock) while the offer is up drops the offer and its password: nothing is stored.
- Rows merged into one (a "Locate…" onto a file already listed) delete their stored passwords; a refusal moves to the
  surviving row. At launch, stored passwords whose row no longer exists are deleted (items outlive an uninstall).
- Lockout or biometry turned off: the screen says biometric unlock is not available and to use the password; "Stop
  Using Face ID" stays in the row menu even then. A cancelled prompt says nothing (the user's choice).
- The password is a Swift `String`: its copies cannot be wiped (AGENTS.md §3.8, "when the type allows"); it is held
  only between the unlock and the answer to the offer. The offer waits for the vault's row, which its storage service has 10 s to
  give (#399): without an answer, or if the user went on in the vault meanwhile, the password is dropped and the offer comes after
  the next unlock. A password already stored is replaced by the one just typed at once.

### Showing the typed password (#318)
- The eye button is the one of the other hidden values. Hidden by default, 30 s after the tap, as soon as the app is not
  active, when the key file picker opens and when the screen goes. Every unlock and every lock hides it too
  (`UnlockModel`), so it is hidden after a wrong password and for another vault.
- Always 30 s here, also when Settings shows an entry's hidden values until tapped again: `entry.reveal_default` is about
  entries, not the master password (owner decision `unlock.reveal_limit`). The 30 s are not extended while typing, unlike
  in the entry editor: hiding takes nothing from the field.
- The text appears on a line under the field. The field stays a secure field: a plain one in its place loses the keyboard
  and the cursor, and opens the password to autocorrection, dictation and third-party keyboards. The cost: a character
  that iOS does not let the user type in a secure field cannot be typed here, shown or not, as before.
- The shown line is ordinary text: a screenshot, a screen recording or a mirrored screen carries it, as every revealed
  value of the app.
- iPad with windows: the Home gesture moves the window to the edge of the screen and iPadOS keeps the app active, so nothing
  hides until the 30 s end (seen on iPadOS 27.3; another app over the full screen does hide it). Expected of every revealed
  value, not tested: #331.
- Not handled: when the field lost the focus and gets it back, iOS clears it at the next key, Delete included (seen on
  iOS 26.5 and 27.3, as before #318). With the text shown, the user sees it. The eye itself never takes the focus.
- Not shown: a space at the end draws nothing, as in every revealed value (#328).

## Intended differences
- `security.biometrics` says "password and/or key file". A vault opened with a key file and no password has nothing
  to put behind biometrics (its key file is already remembered by location), so it is not offered biometric unlock.
  A password stored earlier is forgotten once the vault opens without one (#42): it would only fail.
  Gating the remembered key file behind Face ID would add a step without convenience: to confirm with the owner (#32).

## Data and compatibility
Part 3: `VaultRecord.biometrics` (`enabled` / `declined`), optional; absent or unknown → not asked (tolerant).
Part 1: none. Part 2: `VaultRecord.keyFileBookmark`, optional; absent in documents written before it (read as no key
file), tolerant decoding like every field of the store (CONVENTIONS.md §Persistence).

## Tests
`AutoLockTests` (15): background delay, a second background keeps the start, inactive never locks, return resets,
delay 0, cover rule, the cover window (shown above `.alert` while not active, gone when active, nothing without a
scene), the session locking an opened vault, an open in progress and a typed password, the background-task rule
(`GraceRule`) and its lifecycle (end, owner released, system expiry, never ended twice; fake UIKit calls), the
delays (30 s / 60 s) and the session choosing one from the open vault (password, biometrics on, biometry turned off;
each case open just inside its delay and locked at it), a declined offer keeping 60 s, and the delay chosen at the first background holding through a second one (review of #143). Seen red:
wiring removed from the session; first-background guard removed; reset on return removed; `isolated deinit` removed;
the password delay set to 61 s. By hand (simulator): snapshot after leaving the app shows the cover in light and dark. On a device:
the device-lock notification, the cover above an open sheet, and the 30 s lock of a vault with Face ID / Touch ID turned on (60 s without).

`VaultBackTests`, `VaultBackFileTests` and `VaultBackScreenTests` (#253): leaving, reopening, Lock from both places, every refused route, the
locks that still apply, the unlocked row always listed; on the app's own stack, the system's back
button hidden and restored with the unsaved state, the greyed one, and a vault popped by UIKit coming back
(iOS 26.5 and 27.3). `VaultRowWordsTests`: "Unlocked" read in the rendered row. The swipes were checked with real gestures on the simulators (PR #275).

`IdleLockTests` and `IdleLockUseTests` (#331): the clock, injected; what locks and what goes with it; what counts as using the app, on a real window.
Screenshots: `docs/assets/screenshots/idle-lock/`.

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

`BiometricUnlockTests` (8) and `BiometricEdgeCaseTests` (11) (part 3, after review rounds 1 and 2: also a failed Face ID unlock then the new password, no
re-store after a Face ID unlock, the late answer, the offer dropped on lock, merged rows and a kept refusal, the launch
sweep, Face ID waiting for the key file, the unavailable notice when reading and when opening, a late answer after a
typed unlock, the items of rows replaced by the saved list; each seen red without its code, the late-answer vault
check excepted, which the cancellation covers; earlier: 8), with a fake store: offer accepted (stored, enabled), declined (nothing stored, not
asked again, opt-in later), no offer without biometry / without a password / left unanswered, Face ID unlock and
cancel, item invalidated, resync of a changed password, opt-out and removal delete the item, persistence. Seen red: the
offer call removed; the resync removed; the deletion on removal removed; the reset on invalidation removed. The real
Keychain and the prompt: on a device only (the simulator has no enrolled biometry for the tests).

`UnlockRevealTests` (10, #318): when it hides, the real field in a window (secure when shown), what VoiceOver is given,
the shown text's lines at the largest size, the wiring. Screenshots: `docs/assets/screenshots/lot-023/unlock-reveal-*`.

## Pending
- The delays become a setting with #103/#87.
- Owner: the shown master password always hides after 30 s, whatever Settings says (`unlock.reveal_limit`, 2026-12-24).
- Owner: the agent's choices of "Locking when nobody uses the app" (#331).

## Lessons
