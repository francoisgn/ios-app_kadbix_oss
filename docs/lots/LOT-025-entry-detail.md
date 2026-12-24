# LOT-025: Entry detail (copy with expiry, reveal, URL open; TOTP and attachments next)

- **Module / layer:** app
- **Model:** Claude Opus 5.5 (kadbix.mac.opus) → Fable 5.2
- **Difficulty:** medium, split into two PRs
- **Issue:** #34 (owner feedback F2, #115)  ·  **Depends on:** LOT-024 #33 in the plan; taken before it (the detail is
  pushed from today's list and moves into the split view with #33)

## Summary
A tap on an entry of an open vault shows its fields; a tap on a field copies it to a local, expiring pasteboard.

| Part | Content | PR |
|---|---|---|
| 1 | Entry screen: standard and custom fields, copy, reveal, URL open, tags, dates; lock pops it | `lot/entry-detail` |
| 2 | TOTP code with its ring (engine LOT-017 #26), attachments preview, history | next |
| later | Password strength and reuse on the entry (owner addition on #34; decision `ui.password_audit`, #99) | #99 |

## Sources
- KeePass standard field names Title, UserName, Password, URL, Notes, and custom `String`s (XSD `TEntry/String`,
  docs/specs/README.md); protected values (`Protected`, `ProtectInMemory`): the engine's `EntryValue`.
- One-time-password field conventions: docs/specs/KDBX-NOTES.md G11, one list in the engine,
  `EntryField.isOneTimePassword` (shown as codes in part 2).
- Pasteboard: `SecurePasteboard` (local-only, expiring; docs/DECISIONS.md security.clipboard_lifetime).
- Content of the test entry: `keepassxc-2.7.6/password.expected.xml` (`keepassxc-cli export`), entry "Sample login".

## Behaviour
- Order: the filled standard fields (user name, password, URL, notes), then custom fields in document order, on a
  slightly accented row background (a light grey in light, a lighter grey in dark); below, every empty standard
  field, its name readable and "Empty" dimmed (no copy, no menu; owner feedback F5, #127). A plain field of white
  space only counts as empty; a password or protected value of spaces is a secret and stays (masked, copyable). OTP
  fields left out until part 2. Fixed greys: Increase Contrast is not handled yet.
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
- No value in descriptions or dumps of `EntryDetail` (AGENTS.md §3.8). Values shown are `String` copies (not wiped).

## Intended differences
- A URL whose host is not ASCII (`https://müller.de/`, `https://例え.jp`) is copied, not opened: the app cannot show
  which host the system would really reach, and a look-alike letter would pass for a real site. The same site written
  in punycode (`xn--…`) opens.
- Only the one-time-password fields of KDBX-NOTES G11 are left out of the list (`otp`, `TOTP Seed`, `TOTP Settings`,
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

## Pending
- Part 2 uses the engine's TOTP (#26, LOT-017).

## Lessons
