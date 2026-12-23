# LOT-025: Entry detail (copy with expiry, reveal, URL open, one-time code; attachments and history next)

- **Module / layer:** app
- **Model:** Claude Opus 5.5 (kadbix.mac.opus) → Fable 5.2; part 2, one-time code: Claude Opus 5.6
  (kadbix.mac.lot.025-otp) → Fable 5.2
- **Difficulty:** medium, split into PRs
- **Issue:** #34 (owner feedback F2, #115)  ·  **Depends on:** LOT-024 #33 in the plan; taken before it (the detail is
  pushed from today's list and moves into the split view with #33)

## Summary
A tap on an entry of an open vault shows its fields; a tap on a field copies it to a local, expiring pasteboard.

| Part | Content | PR |
|---|---|---|
| 1 | Entry screen: standard and custom fields, copy, reveal, URL open, tags, dates; lock pops it | `lot/entry-detail` |
| 2, code | The one-time code with its remaining time (engine LOT-017 #26) | `lot/otp-display` |
| 2, rest | Attachments preview, history | next |
| later | Password strength and reuse on the entry (owner addition on #34; decision `ui.password_audit`, #99) | #99 |

## Sources
- KeePass standard field names Title, UserName, Password, URL, Notes, and custom `String`s (XSD `TEntry/String`,
  docs/specs/README.md); protected values (`Protected`, `ProtectInMemory`): the engine's `EntryValue`.
- One-time-password field conventions: docs/specs/KDBX-NOTES.md G11, one list in the engine,
  `EntryField.isOneTimePassword`; codes and their periods: RFC 6238 §4 (docs/lots/LOT-017-otp.md).
- Redraw of the code: SwiftUI `TimelineView` with `PeriodicTimelineSchedule`, on whole seconds of the clock.
- Pasteboard: `SecurePasteboard` (local-only, expiring; docs/DECISIONS.md security.clipboard_lifetime).
- Content of the test entry: `keepassxc-2.7.6/password.expected.xml` (`keepassxc-cli export`), entry "Sample login".

## Behaviour
- Order: the filled standard fields (user name, password, URL, notes), then custom fields in document order, on a
  slightly accented row background (a light grey in light, a lighter grey in dark); below, every empty standard
  field, its name readable and "Empty" dimmed (no copy, no menu; owner feedback F5, #127). A plain field of white
  space only counts as empty; a password or protected value of spaces is a secret and stays (masked, copyable). The
  one-time-password fields are not listed: they give one row, the code. Fixed greys: Increase Contrast is not handled yet.
- Kinds: password and protected custom fields are secret; URL; notes (multi-line); others text. Masked
  ("••••••••" until the row's eye button shows it): the password and every value the file protects, standard ones
  included (a KeePass user can protect the user name, URL or notes). Since #167 the eye shows a value for 30 s, or
  until tapped again in the toggle mode (`entry.reveal_default`, stored under `entry.revealMode`, tolerant read), and
  every shown value hides again when the screen goes away, the vault locks or the app leaves the foreground, its
  timer cancelled (`RevealState` in the engine). Rows are identified by position (a file can repeat a key).
- A tap on a field copies its value (`SecurePasteboard`, the chosen lifetime, 1 min by default (#103), local-only); "Copied" shows on that row; the footer
  says how long the copy lasts. Since #167 each filled field also has a copy button on the right, and a hidden one
  its eye button next to it; neither for an empty or non-text value. Row menu and leading swipe: Copy, "Open <host>"
  (URL; for a masked URL, only once shown).
- A URL opens only when it is `http` or `https` with an ASCII host and no user, password or backslash; the button
  names the host and port ("Open example.com:8443"). `cmd://`, `javascript:`, field references, look-alike hosts and
  the rest are only copied.
- The entry's values live in the opened outline (`DatabaseOutline.EntryRow.entry`), dropped when the vault locks;
  a lock pops entry screens in the lock itself (`VaultSession.lockOpenVault`) and any failure or other vault through
  `unlockChanged`; a stale screen shows "Entry Not Available". A value that is not text (non-UTF-8 protected bytes)
  copies nothing.
- One-time code (part 2): one row for the entry, whichever convention holds it, under the user name and the password.
  - Shown: the digits in two groups (3 + 3, 3 + 4, 4 + 4), the seconds left as a number, and a ring that steps with it.
    The number carries the time without the ring or a colour; nothing is animated, so Reduce Motion changes nothing.
    At the accessibility text sizes the time goes under the code; a code too wide breaks between its groups.
  - New code: the row redraws on whole seconds of the clock, where the periods start (T0 = 0), from the tick's own date.
    The code itself is computed once per period: each computation leaves a copy of the seed that cannot be wiped (LOT-017).
  - Copy: a tap, the copy button or the menu copies the code valid at that moment, digits only, like any field
    (`SecurePasteboard`, the chosen lifetime). "Copied" goes away with the code it was about, when Edit opens, and when
    any value of the entry changes (`EntryDetail.Copyable`), so it never stands next to a value that was not copied.
  - Not masked: the mask is for the password and the values the file protects, and a code is neither. It expires within
    its period, it does not give the seed, and its countdown means nothing next to dots. It hides (dots) as soon as the
    app is not active, and goes with the entry on lock. No decision covers a code yet:
    the owner is asked (#317), and masking it stays a change of this one row.
  - HOTP: no code in the beta (#320). The next one moves the counter in the vault, an edit Kadbix does not make yet; the
    stored counter's code may be used already. The row says so.
  - The largest text sizes have no room for "Copied" next to the name: the copy button's symbol turns into a check in
    the same place. At every size the row keeps its height, so the rows below never move. Same on the other fields.
  - No code when the fields are malformed or ambiguous: the row says what is wrong (one message per `OTPError`), never
    the value.
  - VoiceOver: "One-Time Code", the digits one by one, "12 seconds left"; no seed anywhere on the screen.
- No value in descriptions or dumps of `EntryDetail` (AGENTS.md §3.8). Values shown are `String` copies (not wiped).

## Intended differences
- A URL whose host is not ASCII (`https://müller.de/`, `https://例え.jp`) is copied, not opened: the app cannot show
  which host the system would really reach, and a look-alike letter would pass for a real site. The same site written
  in punycode (`xn--…`) opens.
- A `TimeOtp-*` or `HmacOtp-*` name KeePass does not define (`TimeOtp-Note`) is an ordinary field: listed, no code.
- Only the one-time-password fields of KDBX-NOTES G11 are replaced by the code in the list (`otp`, `TOTP Seed`, `TOTP Settings`,
  `TimeOtp-*`, `HmacOtp-*`); other fields that look like OTP data (for example `TOTP backup codes`) are listed like any
  custom field, masked when the file protects them.

## Data and compatibility
None (nothing persisted).

## Tests
`EntryDetailTests` (17): field order and OTP exclusion, kinds and masking, values (Unicode) and tags, protected standard
fields and empty ones, repeated keys and the G11 names, entries in sub-groups, URL policy (schemes, host, user part,
backslash anywhere, look-alike host, encoded byte, port in the button), a non-UTF-8 password (listed, masked,
nothing copied), entries in the recycle bin, no leak, navigation, the pop in the lock itself and from the toolbar. Seen red: any scheme;
no pop on lock; the pop only in `unlockChanged`; OTP fields shown; protected standard fields shown; user part allowed;
non-ASCII host allowed; no recursion; no recursion into the bin; no pop in `unlockChanged`; backslash allowed; a
non-UTF-8 password dropped; ids by key. The description test passes without `EntryDetail`'s own
description too (the engine redacts values): it guards a future field type. Screenshots: `docs/assets/screenshots/lot-025/`. On a device: copy and paste into another app, expiry; a lock (manual, auto-lock, device lock) with an entry on screen; a revealed value after a trip to the background (masked again); the masked URL's menu.

Part 2, code: `OneTimeCodeTests` (engine, date injected: the 18 RFC 6238 vectors, each convention, both sides of a change
of code, groups, HOTP, one malformed entry per reason, no leak) and `OneTimeCodeRowTests` (app: the fixture's two codes,
the row's place, the copy at the tap, hidden when not active, the messages in French, the wiring). Seen red against
stubs. By taps on the simulator (scratch UI test, not committed): the change seen from outside the app, the copy pasted
in the editor, the way back from the background, the lock, the auto-lock, no "Copied" left after an edit, and the rows
keeping their place at the copy. On a device: VoiceOver by ear, the copy pasted in another app.
Screenshots: `docs/assets/screenshots/lot-025/code-*.png`.

## Pending
- Attachments preview and history (#34).
- HOTP: making the next code, which edits the vault (#320; none in the beta).

## Lessons
