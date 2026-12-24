# LOT-017: One-time passwords (HOTP, TOTP) and their three conventions

- **Module / layer:** engine (KDBXKit, UI-free, Linux and Apple)
- **Model:** Opus 5.5 (kadbix.mac.opus) → Fable 5.2 (adversarial review); merged with `develop` and completed by
  Opus 5.6 (kadbix.mac.lot.017), as a new PR that replaces #152
- **Difficulty:** easy (`difficulty: easy`)
- **Issue:** #26  ·  **Depends on:** #19 (closed)

## Summary
As a user whose entries hold a two-factor secret, I see the current code in Kadbix (LOT-025 part 2 shows it, `OneTimeCode`). This
lot computes the codes and reads the secret and settings from the three ways KeePass clients store them. Writing
them is out of scope (KDBX-NOTES G11: new entries need a decision).

## Sources
Read 2026-12-09 (quotes kept short; vectors in `Packages/KDBXKit/Tests/KDBXKitTests/Fixtures/vectors/otp.json`).
- RFC 4226 (HOTP, December 2005), https://www.rfc-editor.org/rfc/rfc4226: §5.2 "HOTP(K,C) = Truncate(HMAC-SHA-1(K,C))";
  §5.3 dynamic truncation ("Let OffsetBits be the low-order 4 bits of String[19]", "Return the Last 31 bits of P",
  reduction "modulo 10^Digit"); "Implementations MUST extract a 6-digit code at a minimum and possibly 7 and 8-digit
  code."; Appendix D, test values (secret ASCII "12345678901234567890", counts 0–9).
- RFC 6238 (TOTP, May 2011), https://www.rfc-editor.org/rfc/rfc6238: §1.2 "TOTP implementations MAY use HMAC-SHA-256
  or HMAC-SHA-512 functions"; §4.1 "default value X = 30 seconds", T0 default 0; §4.2 "T = (Current Unix time - T0) /
  X, where the default floor function is used", and "MUST support a time value T larger than a 32-bit integer";
  Appendix B (8-digit codes, SHA-1/256/512; seeds of 20, 32 and 64 bytes from Appendix A's code).
- RFC 4648 (Base32, October 2006), https://www.rfc-editor.org/rfc/rfc4648: §6 alphabet and padding, §10 vectors;
  §3.2 and §3.3 allow the referring specification to relax padding and ignored characters.
- KeePass, https://keepass.info/help/base/placeholders.html (OTP section, "KeePass 2.x Only"): `HmacOtp-Secret`,
  `-Secret-Hex`, `-Secret-Base32`, `-Secret-Base64`, "Exactly one of these fields must be present"; the plain form is
  "the UTF-8 encoding of the value"; `HmacOtp-Counter` "The default value is 0", "KeePass updates the counter value
  automatically"; `TimeOtp-*` secret fields alike; `TimeOtp-Length` "The default value is 6; the maximum is 8";
  `TimeOtp-Period` "The default value is 30"; `TimeOtp-Algorithm` HMAC-SHA-1 (default), HMAC-SHA-256, HMAC-SHA-512.
  No HOTP length or algorithm field.
- Key Uri Format (KeePassXC's `otp` field), https://github.com/google/google-authenticator/wiki/Key-Uri-Format (edited
  2018-11-26): "otpauth://TYPE/LABEL?PARAMETERS", types hotp and totp; `secret` REQUIRED (Base32); `algorithm` SHA1
  (default), SHA256, SHA512; `digits` "The default is 6"; `counter` REQUIRED for hotp; `period` "The default value is
  30".
- Legacy `TOTP Seed` / `TOTP Settings` ("period;digits"): docs/specs/README.md §TOTP (de facto, secondary sources).

## Behaviour
- `OneTimePassword.hotp` (RFC 4226 §5.3) with SHA-1, SHA-256 or SHA-512 (CryptoKit, swift-crypto on Linux), 6 to 8
  digits, leading zeros kept; other digit counts throw `.invalidDigits` (never a trap). `code(at:)` throws
  `.invalidTime` for a date before 1970, not finite, or beyond 64-bit seconds. `timeStep` (RFC 6238 §4.2, 64-bit; none before 1970 or for a period under 1 s) and
  `secondsRemaining` (for the countdown ring).
- `OTPConfiguration(entry)`: nil when the entry has no one-time-password field (keys `otp`, `TOTP Seed`,
  `TOTP Settings`, `TimeOtp-*`, `HmacOtp-*`: `EntryField.isOneTimePassword`, the one list of the engine, which the
  entry detail uses too and search (LOT-024) will). Order when several conventions are present (no
  source defines one; Kadbix's choice): the `otp` URI, then `TimeOtp-*`, then `HmacOtp-*`, then the legacy seed.
  HOTP from KeePass fields: 6 digits, SHA-1.
- Fall-through: an `otp` field holding only white space counts as absent, unless another `otp` field holds something: the
  two are then a repeat with different values (below), in either order; an `otp` value that is not a URI Kadbix
  reads (`.unsupportedFormat`: not `otpauth://totp|hotp`, or Steam) gives way to the next convention present. The
  URI's type is checked before its parameters, so any other type (`yaotp`, `motp`…) is `.unsupportedFormat` whatever
  its secret holds. A
  malformed value inside the convention used (an `otpauth` URI without a secret, bad digits…) throws: a second
  convention never hides a broken first one silently.
  A field of the convention used, or a URI parameter Kadbix reads, stored twice with different values throws
  `.ambiguousSecret`: KeePass's entry help says a name "must be unique (within the entry)" and no source says which one
  counts. Only the names Kadbix reads are checked: a `TimeOtp-Note`, which KeePass does not define, changes nothing
  and is no one-time-password field (`EntryField.isOneTimePassword`). Bytes that are not text throw too (`.invalidSecret` for a KeePass or legacy secret, `.unsupportedFormat` for
  `otp`, which gives way like any unreadable URI, or for a setting), rather than read as absent or as the default.
  `TOTP Settings` without `TOTP Seed` throws `.missingSecret`.
- Refused with an `OTPError`, never turned into a code: no or several KeePass secret fields, a secret empty or invalid
  in its encoding, digits outside 6–8, a period ≤ 0 or not a number, a negative or non-numeric counter, another
  algorithm, an `hotp` URI without its REQUIRED `counter` (`.invalidCounter`), a URI that is not
  `otpauth://totp|hotp`, a Steam variant (`encoder` parameter, or "S" as the digits of
  `TOTP Settings`: both `.unsupportedFormat`). Each case has its own error (tests pair input and error).
- An `otp` label with a raw space ("Example:alice smith") or a raw `#` ("Team #2:alice") is read: both are
  percent-encoded before parsing, so the result does not depend on the Foundation version and a `#` does not start a
  fragment that would swallow the parameters (the Key Uri Format has no fragment).
- URI parameter names are read in either case (`SECRET=`, `DIGITS=`…), and so are the type and the `algorithm` value;
  the Key Uri Format writes them in lower case (names) and upper case (algorithm values) but no source forbids
  another case. `TimeOtp-Algorithm` is trimmed of spaces and line breaks, like the number fields and the parts of
  `TOTP Settings`.
- Secrets (AGENTS.md §3.8, "zeroed when the type allows"): the decoded secret goes into `SecretBytes` as soon as it is
  decoded (a later refusal releases and wipes it); Base32's symbol buffer, the hex digits' copy and Base64's `Data`
  are wiped; `code()` reads the stored buffer without copying it. Not wiped, because the types do not allow it: the
  entry's `String` values the secret is read from (and the trimmed or encoded `String` copies of an `otp` URI), and
  the `SymmetricKey` CryptoKit builds for each HMAC.
- Descriptions and mirrors show kind, digits and algorithm only.
- Edit and save: an edit of anything else keeps these fields byte for byte, with their order and protection, in the
  entry and in the history item it adds (lesson K4). The entry editor lists them as custom fields. It hides the ones
  that hold the secret (`EntryField.isOneTimePasswordSecret`: `otp`, `TOTP Seed`, `TimeOtp-Secret*`,
  `HmacOtp-Secret*`) behind the eye button even when the file stores them unprotected
  (`EntryDraft.CustomField.hidesValue`); what the file stores, the `Protected` flag included, does not change.
- A hidden secret that holds a value is locked in the editor: dots and "Show the value to edit it.", no text field
  (`EntryDraft.CustomField.isLocked`). iOS empties a secure field at the first key typed or deleted after it takes the
  focus, so one stray key would replace a seed, and it offers to save what was typed there in Apple's Passwords (both
  seen on the iOS 27.3 simulator). So a seed is never in a secure field: a new one is shown from its first character,
  for 30 s after the last edit whatever the mode of the eye button (`RevealState.showWhileTyped`: the user did not tap
  it), then locked. A stored seed stays hidden and locked when its field gets another name in the editor, so a stray key
  in the name does not show it; once saved under that name, it is an ordinary field. The same loss for passwords and
  other protected fields is #217.
- The entry detail lists none of these fields: it shows the code (LOT-025 part 2).

## Intended differences
- Base32 is read leniently: either case, white space anywhere (spaces, tabs, line breaks: Unicode White_Space, so a
  `TOTP Seed` pasted with a trailing line break reads like an `otp` URI, which is trimmed), padding optional (secrets
  are often typed by hand or shown grouped). Still refused: other characters and lengths no byte count gives.
- Codes of fewer than 6 digits are refused (RFC 4226 minimum), though KeePass states no minimum for `TimeOtp-Length`.

## Data and compatibility
None: nothing written. The HOTP counter is read, never incremented here.

## Tests
`OneTimePasswordTests` (27 tests; 23 malformed cases, each paired with its error; 7 out-of-range digit counts):
RFC 4226 Appendix D, RFC 6238 Appendix B (18 values, T up to 2603), four HOTP counters from 2^32 to 2^64 − 1
(`hotp64` in `otp.json`, codes from Python's `hmac`; RFC 6238's own vectors all stay below 2^32), RFC 4648 §10 and the Key Uri example, lenient
Base32, each convention and encoding, defaults, order (`otp` > `TimeOtp-*` > `HmacOtp-*` > legacy), fall-through,
invalid dates, a raw space and a raw `#` in the label, parameter names in upper case, a trimmed `TimeOtp-Algorithm`,
a legacy seed with a tab and a line break, line breaks around the settings, repeated fields and URI parameters, bytes that are not text, other URI types falling through, the key list, no secret in descriptions. The vectors were also checked with
Python's `hmac` before use. `OTPFixtureTests` (2 tests): the KeePassXC 2.7.6 file (KDBX 3.1) and the KeePass 2.62 file
(`kdbx40-aeskdf-aes`) each give the `otp` URI entry (30 s, 6 digits, SHA-1) and the `TimeOtp-*` entry (60 s, 8 digits,
SHA-256), with codes computed apart with Python's `hmac`. Mutations: dropping the 31-bit mask fails 26 checks;
ignoring the `otp` field fails 3 tests; no fall-through fails 1 test; "S" read as digits fails 1 case; dropping the
counter's high 32 bits fails the 2^32 test; case-sensitive parameter names fail the upper-case test; no `counter`
check for `hotp` fails 1 malformed case. Without the
space encoding the raw-space test still passes on macOS: the encoding is there for other Foundation versions.

`OTPEditSaveTests` (3 tests): each convention, protected or stored in clear, with odd spelling and white space, goes
through `EntryDraft`, `VaultWriter` and a new open with the same bytes, protection and code, history included (trimming
the draft's values fails it); a secret stored in clear is hidden in the editor and stays unprotected in the file; a hidden secret is locked. App:
`EntryDetailTests`, `HmacOtp-*` and `TOTP Settings` left out of the detail; `EntryRevealTests`, the editor's
wiring for a seed.

## Pending
- Writing the fields and HOTP counter updates (#320; with LOT-040, after the G11 decision).

## Lessons
None yet.
