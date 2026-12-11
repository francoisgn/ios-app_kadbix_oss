# CI: what runs where, and why

Principle: **Linux first, macOS only when it tells something Linux cannot**; never pay a macOS run for a draft.
Sources and prices: [docs/research/PLATFORM.md](research/PLATFORM.md) §5.

| Workflow | Trigger | Runner | Checks |
|---|---|---|---|
| `ci.yml` › SwiftLint | every PR push, `develop` | Linux container | style, `--strict` |
| `ci.yml` › pre-commit | every PR push, `develop` | Linux | the commit hooks of `.pre-commit-config.yaml` (YAML, JSON, merge markers with `--assume-in-merge`, large files, private keys, ShellCheck, Ruff), SwiftLint and gitleaks skipped (own jobs) |
| `ci.yml` › KDBXKit tests (Linux) | every PR push, `develop` | `swift:6.2` container | the whole engine test suite |
| `ci.yml` › KDBXKit tests (macOS) + iOS build | **ready** PR touching `Packages/`, `develop` | macOS | Apple crypto backend, iOS SDK build |
| `ci.yml` › App build + tests | **ready** PR touching `App/` or `Packages/`, `develop` | macOS | app, AutoFill extension and app tests, unsigned, on one iPhone and one iPad simulator (newest iOS runtime of the image, picked at run time) |
| `compile-check.yml` | draft PR with label `compile-check` | macOS | compile only, no tests: the engine, then the app and its tests (`build-for-testing`) |
| `harness.yml` | PRs, issues, schedule | Linux | labels, PR hygiene, docs (markdownlint, links, README, diagrams, actionlint, zizmor), security (Semgrep, Trivy, gitleaks), dashboard |
| `intake.yml` | issue/PR opened by a non-member | Linux | labels `third-party` + `needs: review` / `status: needs-triage` |

## Runners and minutes

- The repository is **public**: GitHub-hosted *standard* runners (Linux and macOS) cost no minutes. The budget is
  the macOS queue time and the feedback delay. Larger runners (`-xlarge`) are billed even on public repositories:
  not used.
- Default macOS label `macos-26` (Xcode 26.x). Repository variable **`MACOS_RUNNER`** switches every macOS job at
  once, e.g. to the Xcode 27 label when an iOS 27 SDK API lands (ADR 0006).
- **No self-hosted runner on this public repository**: a fork's PR could run code on the owner's Mac.
- Draft PR: the macOS jobs run on Linux and fail in one second (they never report green on a draft); marking the
  PR ready runs them for real; converting back to draft cancels them.
- Change detection skips macOS when a PR touches neither `Packages/` nor `App/` (a skipped job counts as passed);
  if detection fails, the jobs run.
- `-quiet`, `-skipMacroValidation`, `-skipPackagePluginValidation`, unsigned builds, `concurrency` cancel on PRs.

## Locally

`scripts/local-check.sh` replays the Linux checks; `swift test --package-path Packages/KDBXKit` is the engine
suite. On the Mac, the same `xcodebuild` lines as `ci.yml`; the app tests read the engine's fixtures in place
(`#filePath`), so they run on a simulator, not on a device.

## Required checks

Ruleset `develop (integration)` (`.github/repo-settings.json`): SwiftLint, pre-commit, KDBXKit tests (Linux), the
Linux jobs that run on every PR. To add once each has been green for a week: KDBXKit tests (macOS) + iOS build,
then the app job. `beta` and `master` require no check: they only receive promotions of `develop` (merge commits)
and hotfixes, whose PR runs the same jobs ([RELEASE.md](RELEASE.md)).
