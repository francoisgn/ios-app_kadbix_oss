<p align="center">
  <img src="docs/assets/banner.png" width="100%" alt="Kadbix banner on yellow: the app icon (a dark glass key shaped like a k), the name, 'Open-source KDBX password manager', and a drawing of a phone with an open vault listing a Banking group and the entries Email and Home Wi-Fi">
</p>
<!-- readme:profile app -->

<h1 align="center">Kadbix</h1>

<p align="center">
  <strong>A free, open-source KeePass password manager for iPhone, iPad and iPhone Duo (Mac next): no paywall, no tracking, your database stays where you keep it.</strong><br>
  <sub>KDBX 4.1 · Face ID · AutoFill (planned) · native Swift and SwiftUI · clean-room</sub>
</p>

<p align="center">
  <a href="https://buymeacoffee.com/francoisgn"><img alt="Buy me a coffee" src="https://img.shields.io/badge/Buy%20me%20a%20coffee-%E2%98%95-FFDD00?logo=buymeacoffee&amp;logoColor=black"></a>
</p>

<p align="center"><sub>English &nbsp;|&nbsp; license <a href="LICENSE">MPL-2.0</a></sub></p>

<table align="center">
  <tr>
    <td align="right"><sub><b>BUILD &amp; SECURITY</b></sub></td>
    <td>
      <a href="https://github.com/francoisgn/ios-app_kadbix_oss/actions/workflows/ci.yml"><img src="https://github.com/francoisgn/ios-app_kadbix_oss/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
      <a href="https://coderabbit.ai"><img src="https://img.shields.io/coderabbit/prs/github/francoisgn/ios-app_kadbix_oss?label=CodeRabbit%20reviews&amp;labelColor=171717&amp;color=FF570A" alt="CodeRabbit reviews"></a>
      <a href="https://github.com/francoisgn/belayline-agentic-harness"><img src="https://img.shields.io/badge/harness-Belayline-111111" alt="Belayline harness"></a>
    </td>
  </tr>
  <tr>
    <td align="right"><sub><b>STACK</b></sub></td>
    <td>
      <a href="Packages/KDBXKit/Package.swift"><img src="https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&amp;logoColor=white" alt="Swift 6.2"></a>
      <a href="docs/adr/0006-platforms-and-design.md"><img src="https://img.shields.io/badge/iOS%20%7C%20iPadOS-26%2B-000000?logo=apple&amp;logoColor=white" alt="iOS and iPadOS 26+"></a>
      <a href="docs/research/PLATFORM.md"><img src="https://img.shields.io/badge/UI-SwiftUI%20%2B%20Liquid%20Glass-0A84FF?logo=swift&amp;logoColor=white" alt="SwiftUI and Liquid Glass"></a>
      <a href="docs/specs/README.md"><img src="https://img.shields.io/badge/format-KDBX%204.1-2b8a3e" alt="KDBX 4.1"></a>
    </td>
  </tr>
  <tr>
    <td align="right"><sub><b>PROJECT</b></sub></td>
    <td>
      <a href="LICENSE"><img src="https://img.shields.io/badge/license-MPL--2.0-brightgreen" alt="license MPL-2.0"></a>
      <a href="docs/research/PASSWORD-RECOMMENDATIONS.md"><img src="https://img.shields.io/badge/strength-ANSSI%20%F0%9F%87%AB%F0%9F%87%B7-002395" alt="Password strength aligned with ANSSI"></a>
      <a href="CONTRIBUTING.md"><img src="https://img.shields.io/badge/PRs-welcome-brightgreen" alt="PRs welcome"></a>
    </td>
  </tr>
</table>

> [!IMPORTANT]
> Early development: the app opens, edits and saves a vault, but this has not been tried on real devices and storage services yet. No public build to install.
> See [Progress](#progress), watch the repository or
> [join an issue](https://github.com/francoisgn/ios-app_kadbix_oss/issues) to help.

> [!NOTE]
> **Kadbix is free, open source and built on spare time. It still has real costs, and your support keeps it going.**
> - **Apple Developer Program:** $99 per year, needed for TestFlight and the App Store.
> - **AI subscription (Claude):** the coding agents that write, test and review the code.
> - **Time and hardware:** evenings and weekends, a Mac and test devices.
>
> Every kind of help counts and is appreciated: a ⭐, a bug report, a test on your device or cloud provider, a review,
> a translation, or code through a pull request. Start with **[How to contribute](CONTRIBUTING.md)**; coding agents
> read **[AGENTS.md](AGENTS.md)** and the **[brief for third-party agents](docs/agents/EXTERNAL-AGENTS.md)**.

**TL;DR**

- 🟢 Free KeePass manager (engine: KDBX 4.x read/write, 3.1 read) for iPhone, iPad and iPhone Duo, MPL-2.0, no ads, no analytics.
- 🟢 Opens your `.kdbx` through the Files app (iCloud Drive, Dropbox, OneDrive, Google Drive, Nextcloud…): no account, no server.
- 🟢 Written clean-room from the official specs, test first.
- 🟠 Early development: editing and saving work, but have not been tried on real devices and storage services yet; no public build, see [Progress](#progress).

## Why

Most KeePass apps on iPhone lock basics (several databases, AutoFill, Face ID, hardware keys) behind a
subscription, evolve slowly, or are open source in name only. Kadbix is the opposite bet:

| | |
|---|---|
| **Free, for real** | Every feature, no subscription, no ads, no analytics. MPL-2.0. |
| **Your files** | Opens `.kdbx` on iCloud Drive, Dropbox, OneDrive, Google Drive, Nextcloud… through the Files app. No account, no server. |
| **Standard** | From the [official specification](docs/specs/README.md): the app opens KDBX 4.1, 4.0 and 3.1; it saves 4.1 and 4.0 to the same file ([#281](https://github.com/francoisgn/ios-app_kadbix_oss/pull/281)). A vault encrypted with Twofish is neither opened nor saved yet ([#64](https://github.com/francoisgn/ios-app_kadbix_oss/issues/64)). A 3.1 vault cannot be saved yet: it will be upgraded to a 4.x copy, never in place (planned, [#107](https://github.com/francoisgn/ios-app_kadbix_oss/issues/107)). Tested on files written by KeePass and KeePassXC ([#75](https://github.com/francoisgn/ios-app_kadbix_oss/pull/75), [#78](https://github.com/francoisgn/ios-app_kadbix_oss/pull/78)); the round trip back into them is still to check ([#24](https://github.com/francoisgn/ios-app_kadbix_oss/issues/24)). |
| **Clean room** | Written from the specs, not from other apps' code ([ADR 0002](docs/adr/0002-clean-room.md)); other clients are [audited critically](docs/research/AUDIT.md). |
| **Native** | Swift 6 and SwiftUI with Liquid Glass, on iPhone and iPad; layouts for iPad windows and iPhone Duo folded or open are planned ([#33](https://github.com/francoisgn/ios-app_kadbix_oss/issues/33)). |
| **Generator** | Passwords and passphrases (EFF word list) with their strength, from My Vaults or from the entry editor; presets from the texts of ANSSI, NIST, the Canadian Centre for Cyber Security, Microsoft's Windows LAPS and Wi-Fi WPA2, quoted in the app; a copy stays on the device and expires. |
| **🇫🇷 ANSSI-aligned** | Password strength follows the French cybersecurity agency: fair, strong and very strong start at the ≈ 65, ≈ 85 and ≥ 100 bits of [ANSSI's guide ANSSI-PG-078](https://messervices.cyber.gouv.fr/documents-guides/anssi-guide-authentification_multifacteur_et_mots_de_passe.pdf) (table 3), the level named next to the generator's length ([sources and quotes](docs/research/PASSWORD-RECOMMENDATIONS.md)). |
| **Safe saves** | Every save is verified before it replaces your file, then read back; a backup of the previous version is kept on the device, and older ones expire ([#208](https://github.com/francoisgn/ios-app_kadbix_oss/pull/208), [#281](https://github.com/francoisgn/ios-app_kadbix_oss/pull/281)), with no screen to list or restore it yet ([#40](https://github.com/francoisgn/ios-app_kadbix_oss/issues/40)). A file changed elsewhere is never overwritten: Kadbix shows the differences and the conflicts, and merges the two versions, automatically if you wish and nothing conflicts ([#25](https://github.com/francoisgn/ios-app_kadbix_oss/issues/25), [#41](https://github.com/francoisgn/ios-app_kadbix_oss/issues/41)). |

## How it works

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/functional-dark.svg">
    <img src="docs/diagrams/functional.svg" width="100%" alt="The path of a vault: your .kdbx file in the Files app is picked in My Vaults, unlocked, checked (else not opened), then open in memory, where you browse, copy, generate and edit until it locks; a save checks the new bytes and the file (else not saved, file untouched), backs up the previous version, replaces the file and reads it back">
  </picture>
</p>

The same in text, as `develop` works today:

| Step | What happens |
|---|---|
| My Vaults | You pick the `.kdbx` file once in the Files app; Kadbix keeps a bookmark to it, not a copy. |
| Unlock | With the password, a key file, or Face ID / Touch ID, which reads the password kept in the Keychain. |
| Check | The key and the file's integrity are checked before anything is shown. If one fails, the vault is not opened and Kadbix says why. |
| Vault open | Decrypted in memory: browse, copy (the copy stays on the device and expires), generate a password, edit. |
| Lock | When you tap Lock, when the device locks, or on your return after a delay in the background. |
| Save | When you tap Save, when you leave the app, and when the vault locks by itself. KDBX 4.x only: a 3.1 vault opens but cannot be saved yet ([#107](https://github.com/francoisgn/ios-app_kadbix_oss/issues/107)). |
| Check before writing | The new bytes are read back in memory, and the file must still be the version you opened. If not, nothing is saved and your file is untouched: Kadbix shows what differs, you choose where the versions disagree, and the merge is saved the same way ([#41](https://github.com/francoisgn/ios-app_kadbix_oss/issues/41)). |
| Back up, replace, read back | The previous version goes to a private folder of the app, the file is replaced, then read back: only then is it said to be saved. If the read-back fails, Kadbix says what is known of the file. No screen lists the backups yet ([#40](https://github.com/francoisgn/ios-app_kadbix_oss/issues/40)). |

What it is made of:

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/architecture-dark.svg">
    <img src="docs/diagrams/architecture.svg" width="100%" alt="What Kadbix is made of: in App/, the SwiftUI screens use the models, which use security, storage and the engine, next to an AutoFill placeholder; in Packages/KDBXKit/, storage uses the database code, which uses the crypto code; outside the repository, the Files app, Apple crypto (swift-crypto on Linux) and the Belayline shared checks used by the workflows">
  </picture>
</p>

| Part | Role | Uses |
|---|---|---|
| `App/Kadbix/`: `Views/`, `DesignSystem/` | SwiftUI screens | the models |
| `Model/`, `Library/` | list of vaults, open vault, edits, saves | security, storage, the engine |
| `Security/`, `Generator/` | biometrics, auto-lock, expiring clipboard, password generator | Keychain, Face ID / Touch ID |
| `Storage/` (app) | coordinated reads and writes, one at a time for saves; the backup folder | the Files app and the storage you chose; the engine's `Storage/` |
| `App/AutoFill/` | placeholder: built with the app, left out of it until M4; planned: passwords and one-time codes (M4), then passkeys (M6, LOT-050) | nothing yet |
| `Packages/KDBXKit/`: `Database/` | read, edit and write the KDBX format | `Crypto/`, `Keys/` |
| `Storage/` (engine) | the save protocol above, and the backups | `Database/` |
| `Crypto/`, `Keys/` | key derivation, ciphers, key files | Apple crypto on the device, swift-crypto on Linux (CI only) |
| `.github/workflows/` | tests on Linux and macOS, security scans | [Belayline](https://github.com/francoisgn/belayline-agentic-harness)'s shared workflows |

The engine is written from the facts in [docs/specs/](docs/specs/README.md), with no code copied from another app
([ADR 0002](docs/adr/0002-clean-room.md)). More: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

Dependencies point inward: app → storage → `KDBXKit`.

## Progress

**Where we are (2026-12-22): 🔴 the TestFlight beta cannot start yet: saving works, auto-lock included, but the round-trip check is open.** The beta is the
MVP: open, read, edit and save a vault, without AutoFill (owner decisions on #8:
[MVP](https://github.com/francoisgn/ios-app_kadbix_oss/issues/8#issuecomment-7874102919), [AutoFill later](https://github.com/francoisgn/ios-app_kadbix_oss/issues/8#issuecomment-7874167712)).

| | On `develop` |
|---|---|
| 🟢 Works in the app | Open a vault from the Files app ([#89](https://github.com/francoisgn/ios-app_kadbix_oss/pull/89)); unlock with a password, a key file ([#106](https://github.com/francoisgn/ios-app_kadbix_oss/pull/106)) or Face ID / Touch ID ([#121](https://github.com/francoisgn/ios-app_kadbix_oss/pull/121)); auto-lock ([#143](https://github.com/francoisgn/ios-app_kadbix_oss/pull/143)); browse groups and entries, copy and reveal fields ([#125](https://github.com/francoisgn/ios-app_kadbix_oss/pull/125), [#216](https://github.com/francoisgn/ios-app_kadbix_oss/pull/216)); password generator ([#101](https://github.com/francoisgn/ios-app_kadbix_oss/pull/101)) |
| 🟢 Works, not yet tried on devices | Create and edit entries and groups ([#211](https://github.com/francoisgn/ios-app_kadbix_oss/pull/211)); save them to the file, verified, with a backup of the previous version ([#208](https://github.com/francoisgn/ios-app_kadbix_oss/pull/208), [#277](https://github.com/francoisgn/ios-app_kadbix_oss/pull/277), [#281](https://github.com/francoisgn/ios-app_kadbix_oss/pull/281)), also when you leave the app and when the vault locks by itself ([#287](https://github.com/francoisgn/ios-app_kadbix_oss/pull/287)); back to My Vaults leaves the vault unlocked, and waits for unsaved changes ([#275](https://github.com/francoisgn/ios-app_kadbix_oss/pull/275)); one-time codes on the entry screen ([#317](https://github.com/francoisgn/ios-app_kadbix_oss/pull/317)); search in the open vault ([#375](https://github.com/francoisgn/ios-app_kadbix_oss/pull/375)); import another KDBX file into the open vault, every entry checked after the save ([#252](https://github.com/francoisgn/ios-app_kadbix_oss/issues/252)); compare and merge a vault that was changed on another device, by hand or automatically ([#395](https://github.com/francoisgn/ios-app_kadbix_oss/pull/395)), with its rules explained in Settings ([#387](https://github.com/francoisgn/ios-app_kadbix_oss/issues/387)) |
| 🟠 Built, no screen yet | Listing a vault's backups ([#40](https://github.com/francoisgn/ios-app_kadbix_oss/issues/40)) |
| 🔴 Before the beta, first | Round-trip check with KeePass and KeePassXC, a release blocker ([#24](https://github.com/francoisgn/ios-app_kadbix_oss/issues/24)); first TestFlight build not out yet ([#184](https://github.com/francoisgn/ios-app_kadbix_oss/issues/184)) |
| 🔴 Before the beta, then | Also on the owner's [critical path](https://github.com/francoisgn/ios-app_kadbix_oss/issues/8#issuecomment-7874102919): adaptive layouts ([#33](https://github.com/francoisgn/ios-app_kadbix_oss/issues/33)); attachments on the entry screen ([#34](https://github.com/francoisgn/ios-app_kadbix_oss/issues/34)); accessibility and localisation pass ([#35](https://github.com/francoisgn/ios-app_kadbix_oss/issues/35)); new-vault wizard ([#42](https://github.com/francoisgn/ios-app_kadbix_oss/issues/42)) |

<!-- harness:begin progress -->
| Lot | State | Done | Lots | Issue / PR |
|---|---|---|---|---|
| M1: Engine reads KDBX 4.x (Linux, no UI) | ⚪ to do | 10/12 | LOT-001 · LOT-002 · LOT-003 · LOT-004 · LOT-005 · LOT-006 · LOT-007 · LOT-008 · LOT-009 · LOT-010 · LOT-011 · LOT-012 | [#4](https://github.com/francoisgn/ios-app_kadbix_oss/issues/4) · [#51](https://github.com/francoisgn/ios-app_kadbix_oss/pull/51) · [#52](https://github.com/francoisgn/ios-app_kadbix_oss/pull/52) · [#54](https://github.com/francoisgn/ios-app_kadbix_oss/pull/54) · [#56](https://github.com/francoisgn/ios-app_kadbix_oss/pull/56) · [#58](https://github.com/francoisgn/ios-app_kadbix_oss/pull/58) · [#63](https://github.com/francoisgn/ios-app_kadbix_oss/pull/63) · [#65](https://github.com/francoisgn/ios-app_kadbix_oss/pull/65) · [#72](https://github.com/francoisgn/ios-app_kadbix_oss/pull/72) · [#75](https://github.com/francoisgn/ios-app_kadbix_oss/pull/75) · [#78](https://github.com/francoisgn/ios-app_kadbix_oss/pull/78) |
| M2: Engine writes, merges, and proves it | 🟠 in review | 4/7 | LOT-013 · LOT-014 · LOT-015 · LOT-016 · LOT-017 · LOT-018 · LOT-019 | [#5](https://github.com/francoisgn/ios-app_kadbix_oss/issues/5) · [#61](https://github.com/francoisgn/ios-app_kadbix_oss/pull/61) · [#67](https://github.com/francoisgn/ios-app_kadbix_oss/pull/67) · [#108](https://github.com/francoisgn/ios-app_kadbix_oss/pull/108) · [#190](https://github.com/francoisgn/ios-app_kadbix_oss/pull/190) · [#192](https://github.com/francoisgn/ios-app_kadbix_oss/pull/192) · [#197](https://github.com/francoisgn/ios-app_kadbix_oss/pull/197) · [#306](https://github.com/francoisgn/ios-app_kadbix_oss/pull/306) · [#332](https://github.com/francoisgn/ios-app_kadbix_oss/pull/332) · [#344](https://github.com/francoisgn/ios-app_kadbix_oss/pull/344) |
| M3: The app opens and reads (TestFlight alpha) | 🟠 in review | 2/7 | LOT-020 · LOT-021 · LOT-022 · LOT-023 · LOT-024 · LOT-025 · LOT-026 | [#6](https://github.com/francoisgn/ios-app_kadbix_oss/issues/6) · [#74](https://github.com/francoisgn/ios-app_kadbix_oss/pull/74) · [#82](https://github.com/francoisgn/ios-app_kadbix_oss/pull/82) · [#83](https://github.com/francoisgn/ios-app_kadbix_oss/pull/83) · [#85](https://github.com/francoisgn/ios-app_kadbix_oss/pull/85) · [#89](https://github.com/francoisgn/ios-app_kadbix_oss/pull/89) · [#105](https://github.com/francoisgn/ios-app_kadbix_oss/pull/105) · [#106](https://github.com/francoisgn/ios-app_kadbix_oss/pull/106) · [#121](https://github.com/francoisgn/ios-app_kadbix_oss/pull/121) · [#125](https://github.com/francoisgn/ios-app_kadbix_oss/pull/125) · [#128](https://github.com/francoisgn/ios-app_kadbix_oss/pull/128) · [#143](https://github.com/francoisgn/ios-app_kadbix_oss/pull/143) · [#149](https://github.com/francoisgn/ios-app_kadbix_oss/pull/149) · [#312](https://github.com/francoisgn/ios-app_kadbix_oss/pull/312) · [#315](https://github.com/francoisgn/ios-app_kadbix_oss/pull/315) · [#317](https://github.com/francoisgn/ios-app_kadbix_oss/pull/317) |
| M4: AutoFill | 🔴 blocked | 0/3 | LOT-030 · LOT-031 · LOT-032 | [#7](https://github.com/francoisgn/ios-app_kadbix_oss/issues/7) |
| M5: Edit and save safely (TestFlight beta) | 🔵 in progress (2 waiting) | 0/4 | LOT-040 · LOT-041 · LOT-042 · LOT-043 | [#8](https://github.com/francoisgn/ios-app_kadbix_oss/issues/8) · [#203](https://github.com/francoisgn/ios-app_kadbix_oss/pull/203) · [#208](https://github.com/francoisgn/ios-app_kadbix_oss/pull/208) · [#211](https://github.com/francoisgn/ios-app_kadbix_oss/pull/211) · [#277](https://github.com/francoisgn/ios-app_kadbix_oss/pull/277) · [#281](https://github.com/francoisgn/ios-app_kadbix_oss/pull/281) · [#376](https://github.com/francoisgn/ios-app_kadbix_oss/pull/376) |
| M6: 1.0 on the App Store | 🔴 blocked | 0/5 | LOT-050 · LOT-051 · LOT-052 · LOT-053 · LOT-054 | [#9](https://github.com/francoisgn/ios-app_kadbix_oss/issues/9) · [#226](https://github.com/francoisgn/ios-app_kadbix_oss/pull/226) |
| Feedback 2026-12-08 (owner, iPhone test) | 🟠 in review | 11/14 |  | [#115](https://github.com/francoisgn/ios-app_kadbix_oss/issues/115) · [#110](https://github.com/francoisgn/ios-app_kadbix_oss/pull/110) · [#112](https://github.com/francoisgn/ios-app_kadbix_oss/pull/112) · [#117](https://github.com/francoisgn/ios-app_kadbix_oss/pull/117) · [#118](https://github.com/francoisgn/ios-app_kadbix_oss/pull/118) · [#128](https://github.com/francoisgn/ios-app_kadbix_oss/pull/128) · [#138](https://github.com/francoisgn/ios-app_kadbix_oss/pull/138) · [#139](https://github.com/francoisgn/ios-app_kadbix_oss/pull/139) · [#140](https://github.com/francoisgn/ios-app_kadbix_oss/pull/140) · [#141](https://github.com/francoisgn/ios-app_kadbix_oss/pull/141) · [#142](https://github.com/francoisgn/ios-app_kadbix_oss/pull/142) · [#147](https://github.com/francoisgn/ios-app_kadbix_oss/pull/147) · [#223](https://github.com/francoisgn/ios-app_kadbix_oss/pull/223) · [#294](https://github.com/francoisgn/ios-app_kadbix_oss/pull/294) · [#311](https://github.com/francoisgn/ios-app_kadbix_oss/pull/311) |
| Import into an open vault: one flow for every format, chosen destination, verified, source deletion proposed | ⚪ to do (2 waiting) | 3/7 |  | [#239](https://github.com/francoisgn/ios-app_kadbix_oss/issues/239) · [#241](https://github.com/francoisgn/ios-app_kadbix_oss/pull/241) · [#258](https://github.com/francoisgn/ios-app_kadbix_oss/pull/258) · [#260](https://github.com/francoisgn/ios-app_kadbix_oss/pull/260) |
<!-- harness:end progress -->

Generated from the issues by `python3 .harness/scripts/readme-progress.py`, never by hand. **Done** counts closed
lots; a lot merged in part counts as open. **State** says what is moving now: "⚪ to do" means that no open lot is
claimed or in review, not that nothing is done. Plan and estimate, M7 (macOS app, after 1.0) included:
[docs/LOTS.md](docs/LOTS.md).

## Quick start

```bash
git clone https://github.com/francoisgn/ios-app_kadbix_oss.git && cd ios-app_kadbix_oss
swift test --package-path Packages/KDBXKit     # engine tests (macOS or Linux, Swift 6.2)
swiftlint lint --strict                        # style
scripts/local-check.sh                         # what CI runs on Linux
```

The app (Xcode 26 or later): open `App/Kadbix.xcodeproj`, scheme `Kadbix`. To sign on your own device, copy
`App/Config/Local.xcconfig.example` to `App/Config/Local.xcconfig` (git-ignored) and set your team. Command line:

```bash
xcodebuild test -project App/Kadbix.xcodeproj -scheme Kadbix \
  -destination 'platform=iOS Simulator,name=iPhone 17' CODE_SIGNING_ALLOWED=NO -quiet
```

## Source map

<!-- readme:begin sitemap -->
```text
App/                — the iOS app: Kadbix (SwiftUI), AutoFill, Config, KadbixTests; open App/Kadbix.xcodeproj
Packages/           — KDBXKit, the UI-free engine (format, crypto, model); builds and tests on Linux
docs/               — architecture, ADRs, specs, research, lots plan (LOTS.md), CI and release notes, diagrams
design/             — App Store captions and layout (appstore/layout.py); the renderer is not here
scripts/            — local-check.sh (what CI runs on Linux) and xcresult helpers, with their tests
tooling/            — offline Excalidraw diagram export
ruff.toml           — Ruff rules for the Python fixture generators
AGENTS.md           — rules for every coding agent working here
CLAUDE.md           — entry point for Claude Code, links to AGENTS.md
CONTRIBUTING.md     — how to contribute (issue, claim, test first, draft PR, review)
CODE_OF_CONDUCT.md  — community rules
SECURITY.md         — how to report a security problem
TRADEMARK.md        — use of the Kadbix name and logo
LICENSE             — Mozilla Public License 2.0
README.md           — this page
```
<!-- readme:end sitemap -->

## Contributing

**Contributions welcome**, from people and from coding agents: bug reports, device and cloud-provider tests,
reviews, translations, code. Start with [CONTRIBUTING.md](CONTRIBUTING.md): an issue, a claim, test first, a
draft PR, a review by another model, then the merge. Coding agents read
[docs/agents/EXTERNAL-AGENTS.md](docs/agents/EXTERNAL-AGENTS.md). Issues open to anyone are labelled
[`external: ready`](https://github.com/francoisgn/ios-app_kadbix_oss/issues?q=is%3Aissue+is%3Aopen+label%3A%22external%3A+ready%22).
Security problems: [SECURITY.md](SECURITY.md), never a public issue.

## License

Code: [Mozilla Public License 2.0](LICENSE). The Kadbix name and logo: [TRADEMARK.md](TRADEMARK.md).
"KeePass" is the password manager by Dominik Reichl; Kadbix is an independent app that reads and writes its KDBX
format and is not affiliated with the KeePass project.

## Support

Kadbix is built on spare time; if it is useful to you, a coffee helps pay the Apple Developer Program and the tooling.

<p align="center">
  <a href="https://buymeacoffee.com/francoisgn"><img alt="Buy me a coffee" src="https://img.shields.io/badge/Buy%20me%20a%20coffee-%E2%98%95-FFDD00?logo=buymeacoffee&amp;logoColor=black"></a>
</p>
