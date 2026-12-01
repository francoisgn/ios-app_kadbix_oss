# 0001 — MPL-2.0 for the code, a trademark policy for the name

**Status:** Accepted — 2026-12-01 (owner)

## Context
Kadbix must be open source (auditable password manager, outside contributions), free on the App Store, and hard to
re-sell as a paywalled clone. The owner rejected non-commercial licences because they are not open source (OSI
definition, criterion 6) and scare contributors.

## Decision
- Code: **Mozilla Public License 2.0** (`LICENSE`), an `SPDX-License-Identifier: MPL-2.0` line at the top of every
  source file. File-level copyleft: modified files stay open; MPL-2.0 is compatible with App Store distribution as is.
- Name and logo: protected by [TRADEMARK.md](../../TRADEMARK.md); forks are welcome under another name and icon.
  Filing the mark (INPI/EUIPO class 9) is the owner's action.
- Contributions: inbound = outbound (MPL-2.0), Developer Certificate of Origin (`Signed-off-by:`), no CLA.

## Alternatives rejected
| Option | Why not |
|---|---|
| GPL-3.0 + App Store exception | Stronger against closed forks, but every contributor must accept the exception; friction for little gain once the name is protected |
| PolyForm Noncommercial, CC BY-NC | Not open source; ambiguous "commercial"; deters contributors and auditors |
| MIT / Apache-2.0 | A closed paywalled fork could take everything |

## Consequences
- A fork may add closed files around Kadbix code; it cannot use the name. Accepted risk.
- `KDBXKit` can be reused by other apps, including commercial ones, as long as its files stay open.
