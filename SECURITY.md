# Security policy

Kadbix holds people's passwords. Security reports are the most valuable contribution there is.

## Reporting a vulnerability

**Never in a public issue, PR or discussion.** Use GitHub's private reporting:
[Security › Report a vulnerability](https://github.com/francoisgn/ios-app_kadbix_oss/security/advisories/new).
Include the version (or commit), the device and OS, steps to reproduce, and the impact. A synthetic database that
shows the problem is welcome; never send a real one.

| Step | Target |
|---|---|
| Acknowledgement | 3 days |
| First assessment | 7 days |
| Fix for a critical issue | as fast as possible, coordinated release |
| Public advisory and credit | after the fix ships, unless you prefer to stay anonymous |

## Scope

In scope: the app, its AutoFill extension, `KDBXKit` (format, crypto, key derivation), data written to disk, the
pasteboard, logs, the build and release pipeline. Out of scope: weaknesses of a user's chosen password or KDF
settings (we warn, we do not refuse), jailbroken devices, the cloud providers' own apps.

## What Kadbix does by design

- No account, no server, no analytics, no third-party SDK in the app (ADR 0003). The only network access is what
  the system does for the Files app providers.
- Clean-room implementation from the official specifications (ADR 0002), official test vectors, fuzzing.
- Every save is verified by reading it back before replacing the previous file (ADR 0004).
