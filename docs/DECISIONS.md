# Operator decisions

The operator's **standing** decisions, read by every agent before it acts. Only rows `in force` bind. A decision
given in a comment or in chat is not one until it is recorded here: the agent that receives it adds the row in its
next commit, quotes the source (link, date), and until then says "recorded: not yet". A new decision that contradicts
one in force names it: the old row becomes `replaced by <date>` (a freeze that ends: `lifted <date>`), so a scope key
has at most one row `in force` (`scripts/decisions-check.py`, run by the docs job; delete this file to switch the
rule off).

Newest first. Scope key: short and stable (`children.max`, `merge.policy`). One sentence per decision. Status:
`in force`, `replaced by <date>` or `lifted <date>`. Not here: architecture decisions (`docs/adr/`) and one-off
answers that are not standing rules.

| Date | Scope key | Decision | Source | Status |
|---|---|---|---|---|
| 2026-12-11 | git.branch_model | Branch model A: `develop` (integration, default; quick Xcode builds) → `beta` (TestFlight through Xcode Cloud) → `master` (App Store), promotions by merge commit, `hotfix/*` from `master` ([RELEASE.md](RELEASE.md), #174) | owner's request, 2026-12-11 (#174) | in force |
| 2026-12-11 | intake.owner_feedback_issue | Immutable: every owner feedback or idea, and each product question or standing instruction it raises, becomes an intent-shaped issue (intent, TDD, DoD) or completes an existing one, linked in the answer; nothing lives only in a chat; only the owner changes this rule, through a DECISIONS row (AGENTS.md §0, #168) | owner, Mac session chat 2026-12-11 | in force |
| 2026-12-11 | orchestration.fable_reviews | A Fable adversarial review starts only once the PR's work is finished and pushed (draft, before "Ready for review"), never on a head that is still changing, and at most two run in parallel (#168) | owner, Mac session chat 2026-12-11 | in force |
| 2026-12-11 | orchestration.model_per_task | Each agent task gets the model it needs (Fable for adversarial reviews, a lighter model for writing and formatting), and token use is kept efficient (#168) | owner, Mac session chat 2026-12-11 | in force |
| 2026-12-09 | generator.strength_reference | Password strength levels follow ANSSI's guide ANSSI-PG-078 v2.0, table 3: fair from 65 bits, strong from 85, very strong from 100; the generator's length slider marks them, and the README states the ANSSI alignment with a link and a French flag (#135) | owner, Mac session chat 2026-12-09 | in force |
| 2026-12-09 | security.autolock_delay | An open vault locks after 30 seconds in the background when Face ID / Touch ID can reopen it, after 60 seconds when it needs the password (#32) | owner, Mac session chat 2026-12-09 | in force |
| 2026-12-09 | security.clipboard_lifetime | A secret copied from Kadbix is local-only and leaves the clipboard after 60 seconds by default; the user can change the duration in Settings, with no "Never" choice (#103, #87) | owner, Mac session chat 2026-12-09 (earlier: [#97](https://github.com/francoisgn/ios-app_kadbix_oss/issues/97#issuecomment-7462225644), option B) | in force |
| 2026-12-08 | brand.icon_tilt_layers | App icon K-Key as glass, not flat (depth, lit rims, one highlight), dark appearance = the light one inverted (yellow key on black), tilted 45° clockwise and built of 3 stacked glass planes (bow ring, stem, arms) on a glass plate that follows the whole key; plane density 84 / 89 / 94 % light, 62 / 76 / 90 % dark and tinted; replaces brand.icon_style (#116) | owner, cloud session chat 2026-12-08 | in force |
| 2026-12-07 | format.kdbx31_save | A vault read from KDBX 3.1 is never saved in place: Kadbix offers to upgrade it, and the upgrade writes a KDBX 4.x copy as a new file, the original left untouched (#22 LOT-013, app flow #107) | owner, cloud session chat 2026-12-07 | in force |
| 2026-12-07 | security.clipboard_lifetime | A secret copied from Kadbix (generator, later entries) is local-only and leaves the clipboard after 60 seconds by default; the user can change the duration in Settings (#103, #87) | owner, Mac session chat 2026-12-07 ([#97](https://github.com/francoisgn/ios-app_kadbix_oss/issues/97#issuecomment-7462225644), option B) | replaced by 2026-12-09 |
| 2026-12-06 | audit.common_passwords | The strength estimator uses a third-party public list of common passwords, credited, taken as published and pinned (SHA-256, source URL), never maintained or edited by the project; which list and its licence are checked at the source in the lot (#99) | owner, Mac session chat 2026-12-06 | in force |
| 2026-12-06 | ui.password_audit | Every entry shows its password strength and whether the password is reused; browse menus sort and filter weak or reused passwords; reuse is computed per vault, in memory only, nothing persisted (#99) | owner, Mac session chat 2026-12-06 | in force |
| 2026-12-06 | generator.wordlist | Passphrases use the EFF large word list (7 776 words, eff.org; CC BY 4.0 per EFF's site-wide notice), credited in About (#97) | owner, Mac session chat 2026-12-06 | in force |
| 2026-12-06 | ui.generator | A password generator usable on its own, with no vault open, and the same generator when creating or editing an entry (#97, LOT-040 #39) | owner, Mac session chat 2026-12-06 | in force |
| 2026-12-03 | brand.icon_style | App icon K-Key as glass, not flat (about 90 % opaque, depth, highlight); dark appearance = the light one inverted (yellow key on black) | owner, Mac session chat 2026-12-03; PR #83 | replaced by 2026-12-08 |
| 2026-12-03 | support.tips_in_app | Optional tips inside the app through In-App Purchase (StoreKit, consumable products the owner creates in App Store Connect); never a banner, reminder or feature in exchange (#87) | owner, Mac session chat 2026-12-03 | in force |
| 2026-12-03 | support.coffee_link | "Buy me a coffee" (francoisgn) only on the website and in the GitHub README, never inside the app (App Review 3.1.1(a)/3.1.3 outside the US storefront, #87) | owner, Mac session chat 2026-12-03 | in force |
| 2026-12-03 | merge.agent | The agent that owns a PR merges it itself (squash) once every check is green and its review rounds are settled (AGENTS.md §8); it does not wait for the owner | owner, Mac session chat 2026-12-03 | in force |
| 2026-12-03 | ui.terminology | In the app's UI a KeePass database is a "vault" (FR « coffre »): "Open Vault" / « Ouvrir un coffre », errors and labels alike; "KeePass database (.kdbx)" appears only where the file format must be explained | owner, Mac session chat 2026-12-03 | in force |
| 2026-12-03 | ui.home | Home screen "My Vaults" (FR « Mes coffres »): databases opened before (recents), pinned ones always on top, each with last modified and last opened dates and its reachability (available / offline / not reachable), with a check action (LOT-022, #31) | owner, Mac session chat 2026-12-03 | in force |
| 2026-12-03 | l10n.languages | The app is localised from now on, English and French first (String Catalog); every new user-facing string ships in both (LOT-026 #35 completes the pass) | owner, Mac session chat 2026-12-03 | in force |
| 2026-12-03 | brand.colors | Main colours are black and yellow: the brand yellow is the app tint (prominent action, pins, selection) with black labels on it; yellow is never used for text on a light background | owner, Mac session chat 2026-12-03 | in force |
| 2026-12-03 | security.biometrics | After the first successful unlock of a database that has a password or key file, offer Face ID / Touch ID for it; if refused, the user can opt in later from that database (LOT-023, #32) | owner, Mac session chat 2026-12-03 | in force |
| 2026-12-03 | app.links_domain | In-app external links (home, privacy, support, source) point to `https://francois-g.com/kadbix/…`, one base constant in `App/Kadbix/Model/AppLinks.swift` | [session](https://claude.ai/code/session_014QH2CJcY71fB24LtKvAsRZ) | in force |
| 2026-12-03 | app.bundle_id | Bundle identifier `app.kadbix` (from the domain kadbix.app); extension `app.kadbix.AutoFill`, tests `app.kadbix.tests` | [session](https://claude.ai/code/session_014QH2CJcY71fB24LtKvAsRZ) | in force |
| 2026-12-03 | app.no_github | Nothing the app user sees refers to GitHub (identifiers, in-app links, App Store page); the repository and its docs may | session above | in force |
| 2026-12-03 | kdf.argon2_lane_minimum | Accept Argon2 memory below 8 KiB per lane the way KeePass computes it (lesson K9, #57, LOT-005b #79); keep refusing version 0x11 | session above | in force |
| 2026-12-03 | app.bundle-id | Bundle identifier `io.github.francoisgn.kadbix` (extension `.AutoFill`, tests `.tests`) accepted to move forward (superseded by `app.bundle_id`: `app.kadbix`); to re-check before the first App Store Connect record (#80) | owner, Mac session chat 2026-12-03; #29 | replaced by 2026-12-03 |
| 2026-12-02 | tests.vectors | Official test vectors live as data in Packages/KDBXKit/Tests/KDBXKitTests/Fixtures/vectors/*.json (with source), never as literals in test code; gitleaks stays on for all code | [session](https://claude.ai/code/session_014QH2CJcY71fB24LtKvAsRZ) | in force |
| 2026-12-02 | git.branches | Agents may push `lot/…`, `fix/…`, `docs/…` branches and open one PR per lot (not only the session branch) | [session](https://claude.ai/code/session_014QH2CJcY71fB24LtKvAsRZ) | in force |
| 2026-12-02 | support.links | README support note: Apple Developer Program, AI subscription (no amount), time; Buy Me a Coffee `francoisgn` | session above | in force |
| 2026-12-02 | brand.icon | App icon and social preview: concept "K-Key" (a k whose ascender is a key bow, black on yellow); sources in `docs/assets/`, alternatives in `docs/research/BRAND-CONCEPTS.md`; the OSI logo is not used (OSI trademark guidelines) | [session](https://claude.ai/code/session_014QH2CJcY71fB24LtKvAsRZ) | in force |
| 2026-12-02 | engine.name | The engine keeps the name `KDBXKit` (KeeForge uses the same name: accepted, descriptive) | [session](https://claude.ai/code/session_014QH2CJcY71fB24LtKvAsRZ) | in force |
| 2026-12-02 | platforms.macos | Native SwiftUI macOS app planned as M7 after iOS 1.0, code kept multiplatform (ADR 0008) | session above | in force |
| 2026-12-02 | fixtures.owner | The owner provides KeePass-written sample databases later, as the second review of the derived facts | session above | in force |
| 2026-12-01 | product.name | The app is named **Kadbix**; App Store subtitle "KDBX password manager"; no "KeePass" in the name | [session](https://claude.ai/code/session_014QH2CJcY71fB24LtKvAsRZ) | in force |
| 2026-12-01 | repo.name | The repository is `ios-app_kadbix_oss` (owner's naming scheme) | session above | in force |
| 2026-12-01 | license | MPL-2.0 for the code, trademark policy for the name (ADR 0001) | session above | in force |
| 2026-12-01 | product.price | Free on the App Store, no paywall, no ads, no tracking | session above | in force |
| 2026-12-01 | engine.method | Clean room from the official specifications; other clients read only to audit, critically (ADR 0002) | session above | in force |
| 2026-12-01 | stack | Swift native (Swift 6, SwiftUI), latest Apple HIG and Liquid Glass; iPhone, iPad and foldable | session above | in force |
| 2026-12-01 | storage | Databases on iCloud Drive, Dropbox, OneDrive, Google Drive… through the Files app (ADR 0004) | session above | in force |
| 2026-12-01 | harness | Belayline harness; third-party issues and PRs flagged for the owner's review | session above | in force |
