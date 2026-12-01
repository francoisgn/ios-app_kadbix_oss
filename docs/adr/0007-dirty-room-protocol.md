# 0007 — Dirty-room protocol: reading GPL clients to close spec gaps and find flaws

**Status:** Accepted — 2026-12-01 (owner). Details ADR 0002 §3(c).

## Context
KeeForge (GPL-3.0, Swift, 2026) is the closest existing client and its code is public: reading it would close the
spec gaps (KDBX-NOTES G1, G2, G3, G7, G10–G12) faster and show flaws to avoid. Kadbix is MPL-2.0: code derived from
GPL code would contaminate it. Facts about a file format are not protected; their expression in code is.

## Decision
- Two roles. The **dirty-room auditor** (a dedicated agent session, never author of a `KDBXKit` lot) may read
  KeeForge, KeePass, KeePassXC or any client. The **clean-room authors** (every session that writes `KDBXKit` or
  `App/` code) never read those sources.
- The auditor's only outputs are
  - `docs/specs/derived/*.md`: facts in plain prose (byte layouts, algorithms stated as an RFC would), each with
    its evidence (path:line at a pinned commit) and a **black-box check** against a file written by KeePass 2.62;
  - `docs/research/AUDIT-<client>.md`: flaws and lessons stated as requirements.
  No code, no pseudo-code mirroring their structure, no identifiers or comments copied, no test data.
- A derived fact enters `KDBX-NOTES.md` as decided only once its black-box check passes on a KeePass-made file
  (KeePass is the reference implementation; KeeForge may be wrong).
- The owner reviews every derived-facts file before a clean-room lot uses it.
- Vulnerabilities found in another client are reported privately to its maintainers by the owner, never in public.

## Alternatives rejected
| Option | Why not |
|---|---|
| Fork or port KeeForge | GPL-3.0: Kadbix would have to be GPL-3.0 (ADR 0001) |
| Anyone reads anything | Contamination risk; no defensible clean room |
| Black-box only | Slower on G2/G3; still used as the confirmation step |

## Consequences
- Faster gap closure with a paper trail (who read what, at which commit).
- `docs/specs/derived/` is read by clean-room authors; the clients' source trees are not.
