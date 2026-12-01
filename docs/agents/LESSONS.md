# Project lessons

Append only. One lesson per line: what happened, what to do instead, the source (PR, issue, link).
The harness lessons (`.harness/docs/LESSONS.md`) apply too.

| # | Lesson | Source |
|---|---|---|
| K1 | AutoFill extensions are killed silently when the KDF needs more memory than the extension may use: check Argon2 `M` against the budget before deriving, and parse XML as a stream, never as a DOM | docs/research/AUDIT.md §3 (KeePassium #353, Strongbox #825, KeeForge memory tests) |
| K2 | Remote saves can be interrupted or overwritten by a provider's stale copy: write, verify, keep a backup, compare before saving, merge instead of overwrite | docs/research/AUDIT.md §3 (Strongbox #872, KeePassium #519); docs/research/PLATFORM.md §4 |
| K3 | The KDBX spec has gaps (3.1 layout, AES-KDF, XML key file v2): never fill them from another client's code; record them in docs/specs/KDBX-NOTES.md | docs/specs/README.md §5, ADR 0002 |
