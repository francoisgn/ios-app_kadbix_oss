# Critical audit of open-source / source-available iOS KeePass clients (for Kadbix)

Date of research: 2026-12-01. Method: shallow `git clone` of public repos (read only, no code copied), GitHub web pages, vendor docs, web search. GitHub REST via `gh` was not enabled in this session, so stars/issue counts come from rendered GitHub pages (WebFetch) and may be rounded. Anything not verified is marked "unverified". Observations only, no code reuse.

## 1. Summary table

| | KeePassium | Strongbox | KeeForge (new, 2026) | AuthPass | OneKeePass | MiniKeePass | KeePass Touch | KeeWeb |
|---|---|---|---|---|---|---|---|---|
| Repo | https://github.com/keepassium/KeePassium | https://github.com/strongbox-password-safe/Strongbox | https://github.com/KeeForge/KeeForge (formerly crazytan/KeeForge) | https://github.com/authpass/authpass | https://github.com/OneKeePass/mobile | https://github.com/MiniKeePass/MiniKeePass | none found | https://github.com/keeweb/keeweb |
| License | GPL-3.0 | AGPL-3.0 text, but "source available" in practice (see notes) | GPL-3.0 | GPL-3.0 | GPL-3.0 (mobile; desktop unverified) | GPL-3.0 | Claims "open source" on App Store, no repo found (unverified) | MIT |
| Last commit (local clone) | 2026-05-23 | 2026-07-17 (tag 1.65.0) | 2026-11-30 | 2026-11-29 | unverified | 2017-10-29; archived 2020-01-25 | n/a | 2026-05-07 |
| Stars / open issues (GitHub page) | ~1.8k / 106 | ~1.5k / 234 | ~185 / 36 | ~2.8k / 152 | unverified | ~885 / 298 (archived) | n/a | ~13k / 434 |
| Maintainers (bus factor) | 1 effective (README: cannot accept code contributions) | 1 effective (two author identities, same person, "Mark McGuill"/"Mark Mc") | 1 main (175 of 214 commits) + 2 minor | 1 main (303 of ~320 recent commits) | 1-2 (unverified) | 0 | unknown | 1 main, slow cadence |
| Business model | Free + paid Premium (sub or lifetime) | Free + Pro (sub / lifetime) | Free, tip jar only, no subscription | Free, no ads, no subscription | Free (App Store listing: ad-free) | Free, dead | Free listing (unverified) | Free |
| Primary UI | UIKit (coordinators); 0 SwiftUI imports found | Objective-C core, mixed UIKit + some SwiftUI | SwiftUI (iOS/iPad) + AppKit (Mac) | Flutter (Dart) | React Native + Rust core | UIKit/ObjC | n/a | JS web app; no native iOS app |

Sources: repo pages above; local clones; https://keepassium.com/articles/keepass-apps-for-ios/ (competitor-authored, treat as biased); https://apps.apple.com/us/app/keepassium-keepass/id1435127111 ; https://onekeepass.github.io ; https://ossinsight.io/analyze/OneKeePass/mobile .

Note: KeePassium's CHANGELOG labels 2.6.173 as "2025-05-23" while the git commit date is 2026-05-23 (typo in a changelog that users and auditors read; minor but telling about release hygiene).

## 2. Per-app detail

### 2.1 KeePassium (https://github.com/keepassium/KeePassium)
- **License / App Store implication:** GPL-3.0. README itself says forks must not be submitted to the App Store because GPL conflicts with Apple terms, and that the project "cannot accept code contributions" (https://github.com/keepassium/KeePassium README, lines on GPL/AppStore). The official App Store app is the author's own copy under separate terms (sole copyright holder). Implication for Kadbix: MPL-2.0 is file-level copyleft and the App Store is workable for MPL-2.0 (no equivalent GPL objection); do not accept outside contributions without a CLA/relicense plan if you ever want a dual-track.
- **Business model:** Free tier = 1 database; Premium ~ EUR19.99/yr or ~EUR79.99 lifetime ("Pro") on https://keepassium.com/pricing/ (App Store lists $19.99 and $29.99 iOS+Mac bundle; prices vary, unverified which is current). The code's `PremiumFeature` enum (local clone, observation only) paywalls: multiple databases, hardware keys (YubiKey), moving entries across databases, QuickType AutoFill, "business clouds", password audit, linked databases, creating entries from AutoFill. Several older paywalled items are commented out, i.e. the paywall has been shifting.
- **KDBX:** read/write KDB, KDBX3, KDBX4; AES, ChaCha20, Twofish, Salsa20; AES-KDF, Argon2 (d/id; bundled C reference Argon2); key files; YubiKey challenge-response (paid). Source: https://github.com/keepassium/KeePassium/wiki and local tree.
- **Architecture:** Swift, UIKit with coordinator pattern (137 files import UIKit, none import SwiftUI in this checkout). Note: a web search summary claimed a 5.2 SwiftUI rebuild; the source does not support that, treat as wrong. Crypto: own wrappers over CryptoKit/CommonCrypto + vendored Argon2 C + vendored Twofish; DOM XML parser (AEXML). Dependencies are vendored (README credits: AEXML, Argon2, Twofish, Yubico SDK, zxcvbn-ios, Toast-Swift), which is low count but no automatic updates.
- **iOS integration:** AutoFill (password, passkeys per issue titles), Face ID, iPad multitasking, Mac Catalyst target present in pbxproj (platformFilter maccatalyst) plus macOS entitlements; 2.6 changelog has many "macOS:" fixes.
- **AutoFill memory limit:** Vendor states the extension has ~120 MB, large files or Argon2 can exhaust it, with either an "Not enough memory" error or a silent kill (https://support.keepassium.com/kb/autofill-memory/). Mitigation offered is user-side: lower Argon2 memory to ~32 MB, shrink the file, or split the database. Developer admits an "early design mistake": a DOM parser that loads the whole XML tree, and that fixing it is "a large all-or-nothing task" (https://github.com/keepassium/KeePassium/issues/353, open since 2024-03). Code has a memory-pressure source and a crash-report screen pointing to a help page.
- **Cloud sync:** Files-app providers plus native "direct connections" (Dropbox, Google Drive, OneDrive, WebDAV code present in `files/data-source/remote`). README concedes Nextcloud "with hiccups" and SFTP/WebDAV "via third-party apps"; sync depends on cloud provider apps' background refresh. Conflict handling: reload-and-merge exists in the save path but users report no true merge UI (see complaints).
- **Quality signals:** Tests: only 3 test files in `KeePassiumTests` (importer + site-password rules); no KDBX round-trip or crypto tests in the public repo. CI: no workflow files in `.github` (only templates). Audit: Cure53 pentest + source audit Oct 2024, 4 findings (3 vulns, 1 weakness, most serious: weak master password allowed without warning), all fixed (https://keepassium.com/audit/2024-10-Cure53.pdf ; https://support.keepassium.com/kb/security-audits/). Recurring issue categories (all open unless noted):
  - Crash on reload: https://github.com/keepassium/KeePassium/issues/557
  - AutoFill stops working / duplicates: https://github.com/keepassium/KeePassium/issues/539 , https://github.com/keepassium/KeePassium/issues/531
  - Passkey login bypasses biometrics: https://github.com/keepassium/KeePassium/issues/545
  - Database vanishes from list after App Protection lock (closed 2026-06): https://github.com/keepassium/KeePassium/issues/527
  - Dropbox "conflict copy on save" (closed): https://github.com/keepassium/KeePassium/issues/519 ; OneDrive writes stopped (closed): https://github.com/keepassium/KeePassium/issues/513
  - AutoFill memory: https://github.com/keepassium/KeePassium/issues/353
- **Critical verdict:**
  - Weakness 1: the AutoFill memory problem is structural (DOM parse of whole XML + Argon2 memory) and left to the user to work around.
  - Weakness 2: paywall on security-adjacent features (YubiKey, audit, QuickType AutoFill) plus a single non-contributable maintainer; thin automated tests and no public CI for a vault-writing app.
  - Weakness 3: sync is "download, edit, upload" with provider quirks; merge of divergent copies is weak, producing conflict copies.
  - Done right: independent third-party audit published with remediation; clear in-app and web explanation of the extension memory limit; Argon2 and ChaCha20 and Twofish fully supported and database formats interoperable.

### 2.2 Strongbox (https://github.com/strongbox-password-safe/Strongbox)
- **License / distribution:** LICENSE.md is AGPL-3.0, but README (clarification dated 2024-12-03) says the repo is deliberately not buildable (artwork, build configs, metadata withheld "for anti-piracy reasons") and calls itself "source available"/possibly proprietary, so it is not OSI-open in practice (https://github.com/strongbox-password-safe/Strongbox README). A competitor claims it "silently went proprietary in March 2023" (https://keepassium.com/articles/keepass-apps-for-ios/, biased source; the README statement is the reliable one). A Privacy Guides forum thread argues it should not be called open source (https://discuss.privacyguides.net, referenced via search; unverified exact URL). App Store implication: AGPL text plus withheld files means no third party can legally-and-practically ship it; the owner distributes under its own terms.
- **Business model:** Free tier "for non-commercial use, lacking some convenience features"; Pro features per https://strongboxsafe.com/pricing/: Face ID/Touch ID unlock and AutoFill, PIN/duress PIN, offline editing, Wi-Fi sync, SFTP/WebDAV hosting, YubiKey, Compare and Merge, breach notifications, favicons. Prices on site: $2.99/mo, $24.99/yr, $124.99 lifetime; App Store listing shows $99.99 lifetime and $19.99/$24.99 yearly (inconsistent, unverified which is current). Also a Setapp build and Superwall paywall code.
- **KDBX:** Password Safe 3, KDB, KDBX 3.1 and 4; Twofish, Argon2d (and Argon2id per source), ChaCha20, AES, Salsa20; key files; YubiKey (Pro).
- **Architecture:** Objective-C core (`model/`), Swift additions, UIKit-first; native macOS app (`macbox`), watch app, widget. Crypto: TomCrypt + libsodium; parsing/UI/cloud "our own" (README). Packages dir small; own cloud code.
- **iOS integration:** AutoFill with QuickType, passkeys, Face ID (Pro), iPad, native Mac app (not Catalyst per tree, unverified).
- **AutoFill memory:** Extension detects an unclean previous exit and shows a message: "last time you used AutoFill you had a crash... usually due to a memory limitation... Argon2 memory settings (should be <= 64MB)" (local source, `CredentialProviderViewController.m`). A user review says it is more memory-efficient than KeePassium on a ~5 MB DB (https://apps.apple.com/us/app/strongbox-password-manager/id897283731, anecdote).
- **Cloud sync:** Native SDK-style integrations (Dropbox, Google Drive, OneDrive), WebDAV, SFTP, Files app, plus Compare & Merge for conflicts (paid). A "Zero edition" without cloud SDKs exists (issue 795 shows it offers only non-recommended storage locations).
- **Quality signals:** No tests visible in repo; no CI workflows (only FUNDING + issue template). Audit: the vendor states no independent code-level audit has ever been done (only a CASA 2 assessment) (https://strongbox.reamaze.com/kb/security-and-privacy/has-strongbox-been-audited-for-security). Issues:
  - WebDAV interrupted upload can corrupt KDBX on server: https://github.com/strongbox-password-safe/Strongbox/issues/872
  - iPadOS/iOS crashes opening Dropbox DB: https://github.com/strongbox-password-safe/Strongbox/issues/855
  - AutoFill crashes: https://github.com/strongbox-password-safe/Strongbox/issues/825
  - Safari freezes during AutoFill: https://github.com/strongbox-password-safe/Strongbox/issues/779
  - Cannot build, parts of repo missing: https://github.com/strongbox-password-safe/Strongbox/issues/784 ; maintenance question: https://github.com/strongbox-password-safe/Strongbox/issues/838
- **Critical verdict:**
  - Weakness 1: "open" in name only; no reproducible build, no tests, no independent code audit; trust rests on one vendor.
  - Weakness 2: the paywall covers biometrics, AutoFill and YubiKey, i.e. basics of daily use, and prices/trial terms differ by page.
  - Weakness 3: non-atomic remote writes (WebDAV) can leave a corrupt vault; large Objective-C core of own cloud code is a large attack/bug surface.
  - Done right: detects an unclean AutoFill exit and tells the user why; offers real database compare-and-merge for diverged copies; broad format support (KDB, KDBX3/4, Password Safe).

### 2.3 KeeForge (https://github.com/KeeForge/KeeForge, announced Mar 2026 on https://sourceforge.net/p/keepass/discussion/329220/thread/1316c06dba/)
- **License:** GPL-3.0. App Store distribution by the owner (https://apps.apple.com/us/app/keeforge/id6759309295). Same GPL/App Store tension as KeePassium; contributions need a CLA for the owner to keep shipping.
- **Business model:** Free, no subscription; optional tip jar (README, ROADMAP).
- **KDBX:** KDBX 4.x read/write; KDBX 3.1 read-only; AES, ChaCha20, Twofish; AES-KDF, Argon2d, Argon2id; key files (binary, hex, XML v1/v2). YubiKey challenge-response: roadmap, not done (some `HardwareKey`/ChallengeResponse code and tests exist, status unverified).
- **Architecture:** Swift 6, SwiftUI iOS 18+ and native AppKit Mac; local Swift packages (KDBXKit, KDBXXML, OneTimeCodes, RemoteFileTransports, SiteMatching); one vendored Twofish. Own KDBX parser/writer and crypto; AES-GCM for in-memory secrets.
- **iOS integration:** AutoFill, QuickType, passkeys (KeePassXC-compatible custom fields), TOTP, Face ID, iPad split view, native Mac app, browser extension bridge.
- **AutoFill memory:** Has an explicit pre-check that refuses to open when the Argon2 memory in the file exceeds the remaining extension budget (test names `AutoFillMemoryLimitTests`), failing early instead of being killed. This is the best handling seen.
- **Cloud sync:** Files providers + native Dropbox/OneDrive + WebDAV/FTP; save-time conflict check, timestamped backup before each save, preserves unknown XML and history; README admits FTP cannot be atomic and may overwrite.
- **Quality signals:** ~195 test files; workflows `tests.yml`, `ios-rc-tests.yml`, `ci-drift.yml`; KeePassXC round-trip release gate. Audits are self-run AI reviews (Claude/Codex) in `docs/audits`, not independent (the ROADMAP ticks "publish audit reports" but these are not third-party). Young (first commit 2026-11-03 in shallow history; real start ~Feb 2026), 185 stars, 1 main developer, project instructions (AGENTS.md/CLAUDE.md) suggest heavy AI-assisted development. Issues: 36 open (not sampled).
- **Verdict:** Weaknesses: (1) bus factor 1 and very young; (2) no independent audit and no YubiKey; (3) feature sprawl (browser bridge, passkeys, Mac, FTP) before maturity. Done right: data-safety gates (backup before save, conflict check, round-trip with KeePassXC) and refusing to unlock rather than crashing when memory is insufficient.

### 2.4 AuthPass (https://github.com/authpass/authpass)
- **License:** GPL-3.0 (App Store build is the author's). **Business:** free, no ads, no subscription (App Store text).
- **KDBX:** KDBX 3 and 4 (Argon2 via FFI, `argon2_ffi`), key files, biometrics. Twofish/YubiKey: unverified/not seen.
- **Architecture:** Flutter/Dart; 120+ pub dependencies, 8 git submodules (several own: kdbx.dart, autofill_service, biometric_storage). Largest dependency surface of all candidates. Own kdbx.dart crypto via pub packages.
- **iOS integration:** iOS AutoFill only arrived in 1.9.12 (2026-08-25) and 1.9.13 (2026-11-09) fixes "AutoFill can no longer fail opening, saving or closing a database" (CHANGELOG), so it is new and unproven; memory-limit handling unverified. No iPad-specific or Catalyst story (macOS app is Flutter).
- **Sync:** Cloud storage via own backends (Dropbox, Google Drive, WebDAV, etc., from `cloud_storage` tests); data-loss issues like https://github.com/authpass/authpass/issues/440 (reload leaves unsaved edits looking clean) and #465 (Save As orphans autofill mirror) are recent.
- **Quality:** tests exist (`authpass/test`), CI workflows (`unit_test`, `ios`, `integration_test`, `driver_test`); no published audit found. Open issues cited: https://github.com/authpass/authpass/issues/460 (edited text returns on save), https://github.com/authpass/authpass/issues/466 (iOS app switcher snapshot unprotected), https://github.com/authpass/authpass/issues/469 (cloud credentials stored without explicit Keychain accessibility), https://github.com/authpass/authpass/issues/470 (quick unlock replaces key file). 3.8 rating from only 39 reviews; a review asks for clipboard auto-clear (https://apps.apple.com/us/app/authpass-password-manager/id1479297675).
- **Verdict:** Weaknesses: Flutter plugin chain on a secret-handling path; weak iOS-native security hygiene (snapshot, Keychain class); AutoFill added late. Done right: cross-platform parity with real CI and free, no-paywall model.

### 2.5 OneKeePass (https://github.com/OneKeePass/mobile ; https://github.com/OneKeePass/desktop)
- GPL-3.0 (mobile, per ossinsight); Rust core, ClojureScript/React Native UI, Swift/Kotlin native modules (https://github.com/OneKeePass/mobile). KDBX 4 only advertised (App Store listing https://apps.apple.com/app/id6448712640, min iOS 15.1). Not cloned (clone failed on the guessed org path); stars, issues, AutoFill, sync: unverified. Critical note: cross-language stack (Clojure + Rust + RN) is hard for the AutoFill extension memory budget (unverified) and for contributors.

### 2.6 MiniKeePass (https://github.com/MiniKeePass/MiniKeePass)
- GPL-3.0, archived 2020-01-25; last commit 2017-10-29. KDB and KDBX 3 (README says KeePass 1.x and 2.x); no KDBX4/Argon2, no AutoFill, Dropbox-app copy workflow only. Dead; useful only as a lesson that file-copy workflows and a GPL app abandoned by one maintainer orphan users. Source: repo README and KeePassium's list article.

### 2.7 KeePass Touch (App Store id966759076, Innervate UG)
- No source repository found; the App Store listing says "open source", reviewers cannot find the code, and KeePassium's article says it is a MiniKeePass fork reluctant to publish under GPL. Treat as unverified/likely non-compliant. Source: https://apps.apple.com/app/id966759076 ; https://keepassium.com/articles/keepass-apps-for-ios/.

### 2.8 KeeWeb (https://github.com/keeweb/keeweb)
- MIT, ~13k stars, 434 open issues, last commit 2026-05-07; Electron + web; no native iOS app. Useful only as a reference for WebDAV/Dropbox/GDrive/OneDrive provider UX in a browser/PWA. iOS AutoFill, Argon2 memory behaviour in the browser: not applicable. Test dir and 8 workflows exist. Bus factor ~1 with a slow cadence.

### 2.9 Others checked
- KyPass: closed source (per https://keepassium.com/articles/keepass-apps-for-ios/, competitor). PassDrop 2 (AGPL-3.0, abandoned 2017, KDB only) and MiKee (GPL-3.0, abandoned 2020, beta) from the same article; neither maintained.
- Not iOS clients but worth noting as format references: KeePassXC (Qt), KeePassDX (Android).

## 3. Cross-cutting observations for Kadbix

1. AutoFill versus Argon2 memory is the number-one iOS-specific failure mode. Observable best practice: pre-flight the KDF memory against the remaining extension budget and fail with a clear message (KeeForge) instead of being silently jetsammed (KeePassium issue 353, Strongbox 825). Streaming/SAX XML parsing and not decoding full-resolution icons would avoid the DOM problem KeePassium admits to.
2. Paywalls hit security basics (YubiKey, AutoFill, biometrics) in both incumbents; Kadbix is free, so this is a clean differentiator, but it removes revenue to fund audits.
3. Single-maintainer projects dominate (KeePassium, Strongbox, KeeForge, AuthPass); abandonment precedent is MiniKeePass. Plan governance, and an MPL-2.0 contribution path (KeePassium cannot accept code).
4. Remote write atomicity: Strongbox 872 (corrupt vault after interrupted WebDAV upload), KeeForge README admission for FTP, KeePassium Dropbox conflict copy 519. Always write temp-then-replace with backup and keep a local last-known-good.
5. Quality is thin in the two incumbents' public repos (KeePassium 3 test files, no CI; Strongbox none visible). Round-trip tests against KeePassXC (KeeForge) are the model to beat.
6. Independent audit exists only for KeePassium (Cure53, Oct 2024); Strongbox says none; KeeForge only AI self-audits.

## 4. What users complain about most (with sources)

- **No real merge for diverged copies / sync conflicts** in KeePassium vs Strongbox's Compare and Merge: r/KeePassium user and Privacy Guides thread (https://discuss.privacyguides.net/t/keepassium-ios-password-manager/22879 ; https://reddit.birdcat.cafe/r/KeePassium, search-result summaries, exact thread unverified). Dropbox conflict copies: KeePassium issue 519.
- **AutoFill failures and memory kills:** KeePassium 353, 539, 531; Strongbox 825, 779; Bitwarden users report the same extension limit (https://community.bitwarden.com/t/important-psa-for-ios-and-argon2-users/51034).
- **Paywalls:** free tier limits (1 database in KeePassium; Biometrics/AutoFill/YubiKey in Strongbox Pro) (https://keepassium.com/pricing/ ; https://strongboxsafe.com/pricing/). Missing AutoFill "create entry" in free tier is a repeated user ask (Reddit summary above).
- **Cloud provider flakiness:** OneDrive/Google Drive/Dropbox failures: KeePassium 513, 543; Strongbox 818, 791, 855, 865 (Cryptomator).
- **Trust/openness:** Strongbox "not really open source" (Privacy Guides forum; Strongbox README clarification); KeePassium owner-only contributions.
- **Missing basics in smaller apps:** clipboard auto-clear request (AuthPass review), slower iOS AutoFill.
- **Passkey friction:** KeePassium 545 (bypasses biometrics), 532 (repeated Touch ID); Strongbox 886, 887.
- Limitation: App Store pages exposed only a handful of reviews; there is no systematic review mining here, and Reddit content comes through search-result summaries (unverified at thread level).

## 5. Unverified / gaps
- Exact star counts/dates (rounded GitHub pages), OneKeePass details, KeePass Touch licence, Strongbox Mac Catalyst vs native detail, and current prices (site and App Store disagree) are unverified.
- The URL cited for Strongbox's README licence statement should be taken as the repo README at https://github.com/strongbox-password-safe/Strongbox (README section "Clarification on OSI compliance", 2024-12-03).
