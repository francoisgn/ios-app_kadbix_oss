# Kadbix

[![CI](https://github.com/francoisgn/ios-app_kadbix_oss/actions/workflows/ci.yml/badge.svg)](https://github.com/francoisgn/ios-app_kadbix_oss/actions/workflows/ci.yml)
[![License: MPL-2.0](https://img.shields.io/badge/license-MPL--2.0-brightgreen)](LICENSE)
[![Swift 6.2](https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white)](Packages/KDBXKit/Package.swift)
[![iOS 26+](https://img.shields.io/badge/iOS%20%7C%20iPadOS-26%2B-000000?logo=apple&logoColor=white)](docs/adr/0006-platforms-and-design.md)
[![SwiftUI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20Liquid%20Glass-0A84FF?logo=swift&logoColor=white)](docs/research/PLATFORM.md)
[![KDBX 4.1](https://img.shields.io/badge/format-KDBX%204.1-2b8a3e)](docs/specs/README.md)
[![CodeRabbit](https://img.shields.io/coderabbit/prs/github/francoisgn/ios-app_kadbix_oss?label=CodeRabbit%20reviews&labelColor=171717&color=FF570A)](https://coderabbit.ai)
[![Belayline](https://img.shields.io/badge/harness-Belayline%200.5-111111)](https://github.com/francoisgn/belayline-agentic-harness)
[![Strength: ANSSI 🇫🇷](https://img.shields.io/badge/strength-ANSSI%20%F0%9F%87%AB%F0%9F%87%B7-002395)](docs/research/PASSWORD-RECOMMENDATIONS.md)
[![PRs welcome](https://img.shields.io/badge/PRs-welcome-brightgreen)](CONTRIBUTING.md)

![Kadbix: the K-Key, a lowercase k whose ascender ends in a key bow, tilted 45° clockwise and built of three stacked dark glass planes on a yellow app icon; "Your keys. Your files. Free." Open-source KDBX password manager for iPhone and iPad, MPL-2.0, no tracking](docs/assets/social-preview.png)

**A free, open-source KeePass password manager for iPhone, iPad and iPhone Duo (Mac next). Native Swift, no paywall, no
tracking, your database stays where you keep it.**

> [!NOTE]
> **Kadbix is free, open source and built on spare time. It still has real costs, and your support keeps it going.**
> - **Apple Developer Program:** $99 per year, needed for TestFlight and the App Store.
> - **AI subscription (Claude):** the coding agents that write, test and review the code.
> - **Time and hardware:** evenings and weekends, a Mac and test devices.
>
> Every kind of help counts and is appreciated: a ⭐, a bug report, a test on your device or cloud provider, a review,
> a translation, or code through a pull request. Start with **[How to contribute](CONTRIBUTING.md)**; coding agents
> read **[AGENTS.md](AGENTS.md)** and the **[brief for third-party agents](docs/agents/EXTERNAL-AGENTS.md)**.
>
> <a href="https://buymeacoffee.com/francoisgn"><img src="https://img.shields.io/badge/Buy%20me%20a%20coffee-support%20Kadbix-FFDD00?style=for-the-badge&logo=buymeacoffee&logoColor=black" alt="Buy me a coffee: support Kadbix"></a>

> [!IMPORTANT]
> Early development: the engine is being built, test first. No app to install yet. Watch the repository or
> [join an issue](https://github.com/francoisgn/ios-app_kadbix_oss/issues) to help.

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

## Architecture

![Kadbix architecture: the SwiftUI app and the AutoFill extension use KDBXKit (format, crypto, model) and a storage layer over the Files app providers; KDBXKit uses Apple frameworks on device and implements the official specs](docs/diagrams/architecture.svg)

Details and functional flows (unlock, AutoFill, save): [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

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

## Getting started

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

## Contributing

**Contributions welcome**, from people and from coding agents: bug reports, device and cloud-provider tests,
reviews, translations, code. Start with [CONTRIBUTING.md](CONTRIBUTING.md): an issue, a claim, test first, a
draft PR, a review by another model, then the merge. Coding agents read
[docs/agents/EXTERNAL-AGENTS.md](docs/agents/EXTERNAL-AGENTS.md). Issues open to anyone are labelled
[`external: ready`](https://github.com/francoisgn/ios-app_kadbix_oss/issues?q=is%3Aissue+is%3Aopen+label%3A%22external%3A+ready%22).
Security problems: [SECURITY.md](SECURITY.md), never a public issue.

## License and trademark

Code: [Mozilla Public License 2.0](LICENSE). The Kadbix name and logo: [TRADEMARK.md](TRADEMARK.md).
"KeePass" is the password manager by Dominik Reichl; Kadbix is an independent app that reads and writes its KDBX
format and is not affiliated with the KeePass project.
