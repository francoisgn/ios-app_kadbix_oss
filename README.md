<p align="center">
  <img src="docs/assets/header.png" width="100%" alt="Kadbix banner: the K-Key, a lowercase k whose ascender ends in a key bow, tilted 45° clockwise and built of three stacked dark glass planes on a yellow app icon; 'Your keys. Your files. Free.'">
</p>
<!-- readme:profile app -->
<!-- TODO(operator): header.png is a copy of the 1280×640 social preview; a dedicated 2560×720 banner (house style §2) is still to make. -->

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
> Early development: the engine is being built, test first. No app to install yet. Watch the repository or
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

- 🟢 Free KeePass (KDBX 4.1 read/write, 3.1 read) manager for iPhone, iPad and iPhone Duo, MPL-2.0, no ads, no analytics.
- 🟢 Opens your `.kdbx` through the Files app (iCloud Drive, Dropbox, OneDrive, Google Drive, Nextcloud…): no account, no server.
- 🟢 Written clean-room from the official specs, test first; saves are verified before they replace your file.
- 🟠 Early development: no app to install yet, see Progress below.

## Why

Most KeePass apps on iPhone lock basics (several databases, AutoFill, Face ID, hardware keys) behind a
subscription, evolve slowly, or are open source in name only. Kadbix is the opposite bet:

| | |
|---|---|
| **Free, for real** | Every feature, no subscription, no ads, no analytics. MPL-2.0. |
| **Your files** | Opens `.kdbx` on iCloud Drive, Dropbox, OneDrive, Google Drive, Nextcloud… through the Files app. No account, no server. |
| **Standard** | KDBX 4.1 and 4.0 read and write, 3.1 read (decryption in LOT-018, XML model in LOT-010) and upgraded to a 4.x copy, never in place, from the [official specification](docs/specs/README.md); works with KeePass, KeePassXC and the others. |
| **Clean room** | Written from the specs, not from other apps' code ([ADR 0002](docs/adr/0002-clean-room.md)); other clients are [audited critically](docs/research/AUDIT.md). |
| **Native** | Swift 6 and SwiftUI with Liquid Glass; iPhone, iPad windows and iPhone Duo folded or open. |
| **Generator** | Passwords and passphrases (EFF word list) with their strength, from My Vaults (from an entry with LOT-040); a copy stays on the device and expires. |
| **🇫🇷 ANSSI-aligned** | Password strength follows the French cybersecurity agency: fair, strong and very strong start at the ≈ 65, ≈ 85 and ≥ 100 bits of [ANSSI's guide ANSSI-PG-078](https://messervices.cyber.gouv.fr/documents-guides/anssi-guide-authentification_multifacteur_et_mots_de_passe.pdf) (table 3), the level named next to the generator's length ([sources and quotes](docs/research/PASSWORD-RECOMMENDATIONS.md)). |
| **Safe saves** | Every save is verified before it replaces your file; conflicts are merged, never overwritten. |

## How it works

![Kadbix architecture: the SwiftUI app and the AutoFill extension (planned) use KDBXKit (format, crypto, model) and a storage layer over the Files app providers; KDBXKit uses Apple frameworks on device and implements the official specs](docs/diagrams/architecture.svg)

Details and functional flows (unlock, AutoFill, save): [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). The same in text:

| Part | Role |
|---|---|
| SwiftUI app | unlock, browse, search, edit, settings; uses `KDBXKit` and the storage layer |
| AutoFill extension | planned: will fill passwords and one-time codes (M4), then passkeys (M6, LOT-050), from the same storage and engine code; today it cancels every request |
| Storage layer | reads and writes the vault through the Files app providers (bookmarks, coordination), merges conflicts |
| `KDBXKit` (Swift package) | format, crypto and model; implements the official specs, uses Apple frameworks on device |

Dependencies point inward: app → storage → `KDBXKit`.

## Progress

<!-- harness:begin progress -->
| Milestone | Lots | State |
|---|---|---|
| M0 Bootstrap: harness, CI, specs, audit, plan | LOT-001 | 🟢 done |
| M1 Engine reads KDBX 4.x | LOT-002 · LOT-003 · LOT-004 · LOT-005 · LOT-006 · LOT-007 · LOT-008 · LOT-009 · LOT-010 · LOT-011 · LOT-012 | ⚪ to do |
| M2 Engine writes, merges, proves it | LOT-013 · LOT-014 · LOT-015 · LOT-016 · LOT-017 · LOT-018 · LOT-019 | ⚪ to do |
| M3 App reads → TestFlight alpha | LOT-020 · LOT-021 · LOT-022 · LOT-023 · LOT-024 · LOT-025 · LOT-026 | ⚪ to do |
| M4 AutoFill | LOT-030 · LOT-031 · LOT-032 | ⚪ to do |
| M5 Edit and save safely → TestFlight beta | LOT-040 · LOT-041 · LOT-042 · LOT-043 | 🔵 in progress |
| M6 1.0 on the App Store | LOT-050 · LOT-051 · LOT-052 · LOT-053 · LOT-054 | ⚪ to do |
| M7 macOS app (after 1.0) | LOT-070 · LOT-071 · LOT-072 · LOT-073 | ⚪ to do |
<!-- harness:end progress -->

Plan and estimate: [docs/LOTS.md](docs/LOTS.md). Once the lots have issues, this table is generated from them
(`python3 .harness/scripts/readme-progress.py`).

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
