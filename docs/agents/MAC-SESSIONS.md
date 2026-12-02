# Mac sessions: what only the Mac does, and how

The Mac (Xcode, simulators, devices, signing) is the bottleneck: it takes only what needs it, the issues labelled
[`needs: host`](https://github.com/francoisgn/ios-app_kadbix_oss/issues?q=is%3Aissue+is%3Aopen+label%3A%22needs%3A+host%22).
Roles and the handoff report: `.harness/docs/MAC-HANDOFF.md`. Everything else in [AGENTS.md](../../AGENTS.md) applies.

## Autonomy contract (paste at the top of an unattended Mac session)

- The owner is not watching: never stop to ask. A needed decision becomes a short comment on the issue ending with
  "Decision needed (owner)", then the next item. Every skipped item goes in the final report.
- Pre-authorised: branches `lot/…`, `fix/…`, `chore/…`, `docs/…`; draft PRs; issue comments and labels on this
  repository; local builds, simulators, the owner's own test devices. Not authorised: merging, repository
  settings, App Store Connect, signing identities, anything on another repository.
- Clean room (ADR 0002): never open another KeePass client's source code. Running KeePass, KeePassXC or other apps
  as black boxes to make fixtures is allowed.
- No secret, no real database: fixtures are synthetic with throwaway passwords (`Fixtures/vectors/*.json`).
- Tokens: read selectively; filter `xcodebuild` output to errors and the final status.
- Repository rules win over this prompt; say so in the report when they conflict.

## Queue (highest value first)

| # | Issue | What the Mac does | Unblocks |
|---|---|---|---|
| 1 | [#29](https://github.com/francoisgn/ios-app_kadbix_oss/issues/29) LOT-020 | Create `App/Kadbix.xcodeproj` with folder-synchronized groups (ADR 0005), app target iOS 26 + extension placeholder, shared scheme, local `KDBXKit` package reference; add the `app` job to `ci.yml` (iPhone and iPad simulators, unsigned, draft gate like the engine job); XcodeBuildMCP profiles without absolute paths or device ids (lesson from SwiftHFR) | every app lot (M3) |
| 2 | [#20](https://github.com/francoisgn/ios-app_kadbix_oss/issues/20) LOT-011 | Reference files from KeePassXC (latest, GUI: KDBX 4.0/4.1 with Argon2d/id, ChaCha20, AES-KDF, XML key file, Twofish if offered) under `Fixtures/keepassxc-<version>/` with a MANIFEST like the existing ones; KeePass 2.62 files come from the owner (Windows or Mono) | #57, #60, #62, #66, G15–G17 checks |
| 3 | [#48](https://github.com/francoisgn/ios-app_kadbix_oss/issues/48) | Run `compile-check.yml`'s `build-for-testing` line locally and fix the scheme if needed | required checks |
| 4 | Benchmarks | `KDBXKIT_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --package-path Packages/KDBXKit --filter Benchmark` on the Mac; add the Apple figures to `docs/PERFORMANCE.md` (Argon2, ChaCha20, Twofish, payload) | budgets |
| 5 | LOT-021 (after #29) | Liquid Glass design system and the K-Key icon in Icon Composer (`docs/assets/icon/`) | M3 screens |

## Report

End every session with a report comment on the umbrella issue of the milestone (M1 #4, M3 #6): done (PR links),
verified (builds, simulators, devices), skipped and why, decisions needed.
