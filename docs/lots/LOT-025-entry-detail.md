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

## Sources
- KeePass standard field names Title, UserName, Password, URL, Notes, and custom `String`s (XSD `TEntry/String`,
  docs/specs/README.md); protected values (`Protected`, `ProtectInMemory`): the engine's `EntryValue`.
- TOTP field conventions `otp`, `TimeOtp-*`, `HmacOtp-*`: docs/specs/KDBX-NOTES.md G11 (shown as codes in part 2).
- Pasteboard: `SecurePasteboard` (local-only, expiring; docs/DECISIONS.md security.clipboard_lifetime).
- Content of the test entry: `keepassxc-2.7.6/password.expected.xml` (`keepassxc-cli export`), entry "Sample login".

## Behaviour
- Order: user name, password, URL, notes (empty standard fields omitted), then custom fields in document order; OTP
  fields left out until part 2.
- Kinds: the password and every protected custom field are secret (masked "••••••••" until "Show"; "Hide" again;
  revealed state reset when the screen goes away); URL; notes (multi-line); others text.
- A tap on a field copies its value (`SecurePasteboard`, 60 s, local-only); "Copied" shows on that row; the footer
  says how long the copy lasts. Row menu and leading swipe: Copy, Show / Hide (secrets), Open in Browser (URL).
- A URL opens only when it is `http` or `https` with a host; `cmd://`, `javascript:`, field references and the rest
  are only copied.
- The entry's values live in the opened outline (`DatabaseOutline.EntryRow.entry`), dropped when the vault locks;
  any lock or failure pops entry screens (`VaultSession.unlockChanged`); a stale screen shows "Entry Not Available".
- No value in descriptions or dumps of `EntryDetail` (AGENTS.md §3.8). Values shown are `String` copies (not wiped).

## Intended differences
None.

## Data and compatibility
None (nothing persisted).

## Tests
`EntryDetailTests` (7): field order and OTP exclusion, kinds, values (Unicode) and tags, empty fields, URL policy, no
leak, navigation and the pop on lock. Seen red: any scheme allowed; no pop on lock; OTP fields shown; a value in the
description. Screenshots: `docs/assets/screenshots/lot-025/`. On a device: copy and paste into another app, expiry.

## Pending
- Part 2 waits for the engine's TOTP (#26).

## Lessons
