# CLAUDE.md

Instructions for coding agents (Claude Code reads this file; other agents read `AGENTS.md`). Product details: [README.md](README.md).

<!-- harness:begin harness -->
## Shared harness: Belayline 0.5.0

This block is managed by `scripts/harness-sync.sh`, which lives in the [Belayline](https://github.com/francoisgn/belayline-agentic-harness) harness repository, not in this repository: do not edit it here (propose changes in the harness). To update: skill `/harness-update`, or, from the root of this repository, clone the harness at the wanted tag next to it (`git clone --depth 1 --branch vX.Y.Z https://github.com/francoisgn/belayline-agentic-harness.git ../belayline`) then run `../belayline/scripts/harness-sync.sh --target .` (`.harness/docs/ADOPTION.md` §Updates).

**Precedence**: the project rules win over the harness. The project records each deviation from the harness, with its reason, in the "Harness overrides" section of its `AGENTS.md`; its settings go in `.harness/config.json`; everything outside this block belongs to the project. Order on a conflict: "Harness overrides" section, then the rest of the project rules (`AGENTS.md`, `CLAUDE.md`), then `.harness/config.json`, then `.harness/docs/`. Report an unresolved conflict in an issue of the project.

@.harness/docs/ESSENTIALS.md

Read as the task requires (not loaded by default): method `.harness/docs/METHODOLOGY.md`, conventions `.harness/docs/CONVENTIONS.md`, lessons `.harness/docs/LESSONS.md` (self-review before every PR), reviews `.harness/docs/REVIEW-ROUNDS.md`, orchestration and model choice `.harness/docs/ORCHESTRATION.md`, branches and releases `.harness/docs/BRANCHING-RELEASE.md`, CI budget and security `.harness/docs/CI-BUDGET.md`, project README `.harness/docs/README-STANDARD.md`, Mac handoff `.harness/docs/MAC-HANDOFF.md`.
Skills: `/intent`, `/lot-start`, `/lot-finish`, `/local-check`, `/review-round`, `/feedback-triage`, `/lessons-check`, `/readme-update`, `/status-report`, `/compliance-review`, `/lesson-propose`, `/harness-update`.
<!-- harness:end harness -->

## The project
Kadbix: free, open-source (MPL-2.0) KeePass KDBX password manager for iPhone, iPad and iPhone Duo, native Swift.
Engine `Packages/KDBXKit` (UI-free, builds on Linux), app in `App/Kadbix.xcodeproj` (scheme `Kadbix`). Every project rule is in
[AGENTS.md](AGENTS.md); the plan in [docs/LOTS.md](docs/LOTS.md).

## Build and tests
- Linux (cloud session): `swift test --package-path Packages/KDBXKit`, `swiftlint lint --strict`, `scripts/local-check.sh`.
- Mac: the `xcodebuild` lines of `.github/workflows/ci.yml` (engine job, `app` job: `xcodebuild test -project App/Kadbix.xcodeproj -scheme Kadbix`); filter output to errors and the final status, never paste full logs.
- Never say "compiles" for Apple-only code you have not built: label the draft PR `compile-check` or hand over to the Mac (`needs: host`).

## Project conventions
- Clean room (ADR 0002): cite `docs/specs/` in code; spec gaps go to `docs/specs/KDBX-NOTES.md`.
- TDD, no duplicated logic, no third-party code in the app (ADR 0003), performance budgets in `docs/PERFORMANCE.md`.
- SwiftUI + Liquid Glass native APIs, layouts by size class (ADR 0006, `docs/research/PLATFORM.md`).
- Token economy: read selectively, one issue per session, write the state on the issue/PR before compacting or starting a fresh session (AGENTS.md §4).

## Branches and CI
Model B: `master` is the protected integration and default branch; squash merges. Draft PRs run Linux jobs only;
"Ready for review" runs macOS (docs/CI.md). Owner exceptions: AGENTS.md §6.
Merge only when `scripts/merge-gate-latest.py <pr>` (the harness gate, latest run per check) says "may merge", pinned to the head sha it prints
(`--match-head-commit <sha>`); every verdict names its head (`— head <sha>`), never a merge on CHANGES REQUESTED (owner
override: AGENTS.md §8), a commit after APPROVED needs a new verdict: AGENTS.md §8 "Merge procedure".

## Project-specific labels
`area:` (format, crypto, storage, app, autofill, security, ci, docs), `external: ready`, `third-party`,
`compile-check`, `spec-gap` (`.github/labels.local.json`).
