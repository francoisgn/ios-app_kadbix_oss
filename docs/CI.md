# CI: what runs where, and why

Principle: **verified once, on the ready PR to `develop`, then promoted without a re-run** (branch model A,
[RELEASE.md](RELEASE.md)); Linux first, macOS only when it tells something Linux cannot; never a run for a draft.
Sources and prices: [docs/research/PLATFORM.md](research/PLATFORM.md) §5.

## When it runs

| Event | What runs |
|---|---|
| Push to a work branch | nothing |
| PR to `develop`, **draft** | nothing (every job reports skipped); label `compile-check` opts in to a compile-only macOS run |
| PR to `develop`, **ready** (opened ready, `ready_for_review`, push or reopen while ready) | everything in the table below; one concurrency group per PR and draft state: a new push or `converted_to_draft` cancels the running jobs; a push on a draft never cancels the ready run (harness #231) |
| The last of CI, CodeQL and Harness ends on a ready PR (each one does) | the merge gate again (`harness-pr.yml` › gate, seconds, Linux), so that the `merge-gate` status follows the CI (#349). The end of any other run of these workflows (issue events, drafts, promotions) shows in Actions as a skipped `Harness PR` run, no minute used |
| Title, body or label edited, PR closed | `harness-pr.yml` only (seconds, Linux): it re-checks the text and the merge gate. Exception: the label `compile-check` on a draft also starts `compile-check.yml`. No scan and no test starts, so their required checks keep the result of the last push (belayline#313, #292) |
| Push to `develop` (merge) | CodeQL only (code-scanning alerts need a base on the default branch); docs-only merges skip it |
| PR `develop → beta`, `beta → master` | the branch-flow guard only (`pr / Flow, issue, changelog`): the code was verified on `develop` |
| Push to `beta` / `master` | nothing on GitHub: Xcode Cloud archives and ships ([RELEASE.md](RELEASE.md)) |
| PR `hotfix/* → master` or `beta` | everything, like a ready PR to `develop` (it never went through `develop`) + the guard |
| Schedule | CodeQL (Tuesday), gitleaks on the whole history + settings drift (Monday), Scorecard (Wednesday), harness sync (Monday), dashboard (daily, Linux, seconds) |

## Jobs of a ready PR

| Workflow › job | Runner | Checks |
|---|---|---|
| `ci.yml` › Ready PR gate + changes | Linux | gate of every `ci.yml` job (ready PR to `develop` or `hotfix/*`), and which code the PR touches |
| `ci.yml` › SwiftLint | Linux container | style, `--strict` |
| `ci.yml` › pre-commit | Linux | the commit hooks of `.pre-commit-config.yaml` (YAML, JSON, merge markers with `--assume-in-merge`, large files, private keys, ShellCheck, Ruff, the tests of `scripts/tests`), SwiftLint and gitleaks skipped (own jobs) |
| `ci.yml` › KDBXKit tests (Linux) | `swift:6.2` container | the whole engine test suite |
| `ci.yml` › Thread Sanitizer (crypto, Linux) | `swift:6.2` container | data races in the parallel Argon2 lanes: the Argon2, BLAKE2b, ChaCha20 and keystream tests with `--sanitize=thread`; only if the PR touches `Sources/KDBXKit/Crypto/` or those tests. Linux x86-64 only, and only the orders of execution met during the run. **Not a required check** (#363) |
| `ci.yml` › KDBXKit tests (macOS) + iOS build | macOS, arm64 | Apple crypto backend, iOS SDK build; only if the PR touches `Packages/` |
| `ci.yml` › App tests (iPhone), App tests (iPad) | macOS, Intel | app, AutoFill extension and app tests, unsigned, one job per device in parallel (#365), each on one simulator (newest iOS runtime of the image, picked at run time), without parallel tests: with them, xcodebuild tests on a clone of the simulator, and both devices failed that way (run 51985503430); only if the PR touches `App/` or `Packages/`. One device failing does not stop the other. Each job prints how many tests ran and is red if none did (`scripts/xcresult-count.py`). On a test failure only: each failing test with its `File.swift:line: message` in the log and step summary (all of them) and in annotations (the first 10) (`scripts/xcresult-failures.py`), and, also when the count is red, the `.xcresult` as the `AppTests-xcresult-iPhone` or `AppTests-xcresult-iPad` artifact (7 days) |
| `ci.yml` › App build + tests (iPhone, iPad simulators) | Linux | the verdict of the two device jobs, under the name that the ruleset requires: red unless both succeeded, also when one was cancelled or never got a machine, or when the gate job itself failed. Skipped only on a draft, a promotion, or a PR that does not touch the app (`scripts/tests/test_app_verdict.py`) |
| `ci.yml` › Dependency review | Linux | SCA: fails on a dependency change with a known high or critical vulnerability |
| `codeql.yml` › CodeQL (actions), CodeQL (swift) | Linux; macOS, Intel | SAST, CodeQL advanced setup; swift builds the app unsigned, only if the PR touches `App/` or `Packages/` |
| `harness.yml` › security | Linux | gitleaks on the PR's commits (the one gitleaks run of the CI) |
| `harness.yml` › docs | Linux | markdownlint, links, README, diagrams, decisions, actionlint, zizmor, `timeout-minutes` |
| `harness-pr.yml` › pr | Linux | branch flow (`beta` ← `develop`/`hotfix/*`, `master` ← `beta`/`hotfix/*`), linked issue |
| `harness-pr.yml` › gate | Linux | harness merge gate (`.harness/scripts/merge-gate.py`): sets the commit status `merge-gate` (latest adversarial verdict on the head, latest run of each check, PR body lines); runs after `pr`, on a PR comment, and when CI, CodeQL or Harness ends (`workflow_run`; a draft's or a promotion's run ends `skipped` and starts nothing). Required on `develop` ([below](#the-merge-gate-as-a-required-status)). A comment on a promotion PR starts it too (the comment event has no base branch): it posts no red status there |
| `coderabbit-trigger.yml` | Linux | posts `@coderabbitai review` (see below); not a check |
| `intake.yml` | Linux | issue/PR opened by a non-member: labels `third-party` + `needs: review` / `status: needs-triage` |

A skipped job counts as passed: a docs-only PR skips the macOS jobs and CodeQL (swift), and the required checks
still report. SAST is CodeQL and SCA is Dependency review + Dependabot alerts, so the harness security job runs
gitleaks only (Semgrep and Trivy off: no double analysis).

## CodeRabbit

`.coderabbit.yaml`: never a draft, no incremental review, vendored and binary files filtered out, no summary written
into the PR description: that edit started a second Harness run that skips `security` and `docs`, and the PR stayed
blocked (#288; since Belayline 1.1.0 a text edit no longer starts those two jobs, #292). Never put `@coderabbitai summary` in a PR description: it is the default placeholder, and the summary
is then written even with the setting off
([schema](https://storage.googleapis.com/coderabbit_public_assets/schema.v2.json), read 2026-12-22). The free OSS tier
gives no automatic review to a repository under 10 stars, so `coderabbit-trigger.yml` posts `@coderabbitai review`
**once, when a PR becomes ready** (opened ready, marked ready, reopened) to `develop` or as a hotfix; never on later
commits, to stay within the free quota (owner, 2026-12-11). Ask again by hand with a `@coderabbitai review` comment.
Dependabot and fork PRs are skipped. The free tier allows about 1 review per hour (CodeRabbit's review footer): the
allowance, like the chat-message limit, is shared by all the owner's repositories, and a request over it is dropped,
not queued; ask again with `@coderabbitai review` after the time CodeRabbit gives.
It needs the secret `CODERABBIT_TRIGGER_TOKEN` (one fine-grained token of the owner, shared by the owner's public
repositories that use the trigger, "Pull requests: read and write" only; owner's keychain service
`github-coderabbit-trigger`, and KeePass): CodeRabbit ignores a comment from `github-actions[bot]` (seen on #178), so without the
secret the job only prints a notice.

## Runners and minutes

- The repository is **public**: GitHub-hosted *standard* runners (Linux and macOS) cost no minutes. The budget is
  the macOS queue time and the feedback delay. Larger runners (`-xlarge`) are billed even on public repositories:
  not used.
- Two macOS labels, one repository variable each (Settings › Secrets and variables › Actions › Variables); a change
  applies to the next run, without a commit:

| Variable | Default | Jobs |
|---|---|---|
| **`MACOS_RUNNER`** | `macos-26` (arm64, Xcode 26.x) | KDBXKit tests (macOS) + iOS build, `compile-check.yml` |
| **`MACOS_APP_RUNNER`** | `macos-26-intel` (Intel, Xcode 26.x) | App tests (iPhone), App tests (iPad), CodeQL (swift) |

- **Why Intel** (owner, #365): on 2026-12-25, 22 of the 64 macOS jobs of the last 30 CI runs had found no arm64 machine
  ("The job was not acquired by Runner"). The Intel jobs are slower, so the app tests are split by device.
- **Time limits of the app test jobs** (#370): 75 minutes for the job, 65 for the test step, the same on both devices. The
  10 green Intel jobs of 2026-12-26 took 16 min 38 s to 33 min 46 s, their test step 15 min 57 s to 32 min 55 s: the
  step limit is about twice the slowest. A failing test can add up to 10 minutes of `simctl diagnose` (LESSONS L72), so a
  red run keeps its failure as long as its build and tests take less than 55 minutes. The 10 minutes above the step are
  for the steps before it (2 minutes at most in these runs) and after it (count or failing tests, 5 minutes at most, then
  the upload). One day of runs is a small sample: measure again before tightening them, and when the suite grows.
- **Back to arm64**: set `MACOS_APP_RUNNER` to `macos-26`. The time limits, set for Intel, are then only wider.
- **Xcode 27**: set **both** variables to `xcode-27` when an iOS 27 SDK API lands (ADR 0006). They are separate because that
  image exists on arm64 only ([changelog](https://github.blog/changelog/2026-10-15-xcode-27-runner-image-generally-available/)):
  one variable could not hold an Intel label and change the Xcode of the arm64 jobs.
- **Intel images are announced to end.** "GitHub will no longer support this architecture on macOS after the macOS 15 runner
  image is retired in Fall 2027"
  ([changelog, 2025-09-19](https://github.blog/changelog/2025-09-19-github-actions-macos-13-runner-image-is-closing-down/);
  [runner-images#13045](https://github.com/actions/runner-images/issues/13045) says August 2027). Both texts are older than
  `macos-26-intel` ([February 2026](https://github.blog/changelog/2026-02-26-macos-26-is-now-generally-available-for-github-hosted-runners/));
  no end date of its own was found for that label (read 2026-12-26). Go back to arm64 before then.
- **Known risk**: `macos-26-intel` jobs are reported to freeze and lose their log, about 1.6 % of the jobs of one
  repository ([runner-images#15596](https://github.com/actions/runner-images/issues/15596), a user's report, open on
  2026-12-26). The step limit does not fire there, and
  the job ends red about 5 minutes after its own limit, with no log: suspect the runner before a test.
- **What is lost**: the app tests no longer run on arm64, the architecture of the devices, so a fault of the app that shows
  only there is not caught by the CI. The engine tests, cryptography included, still run on arm64.
- **Account limit**: 5 macOS jobs at once on a Free, Pro or Team plan
  ([limits](https://docs.github.com/en/actions/reference/limits)), shared by all the owner's repositories. A ready PR that
  touches the engine uses 4 (3 on Intel, 1 on arm64), so a second one waits in part.
- **No self-hosted runner on this public repository**: a fork's PR could run code on the owner's Mac.
- `-quiet`, `-skipMacroValidation`, `-skipPackagePluginValidation`, unsigned builds, `concurrency` cancel on PRs.
- Workflows: top-level `permissions: contents: read` (or none), escalated per job; actions pinned by full SHA
  (Settings › Actions requires it); `persist-credentials: false`; no `pull_request_target` with a checkout.

## Locally

`scripts/local-check.sh` replays the Linux checks (the pre-commit step also runs `python3 -m unittest discover -s scripts/tests`); `swift test --package-path Packages/KDBXKit` is the engine
suite. On the Mac, the same `xcodebuild` lines as `ci.yml`; the app tests read the engine's fixtures in place
(`#filePath`), so they run on a simulator, not on a device.

## Required checks and settings

Rulesets in `.github/repo-settings.json`, applied by `.harness/scripts/repo-settings.py`:

- `develop (integration)`: every job of a ready PR above except Thread Sanitizer and the two device jobs, gates included (a failed gate must not pass by skipping
  everything): Ready PR gate + changes, SwiftLint, pre-commit, KDBXKit tests (Linux), KDBXKit tests (macOS) + iOS
  build, App build + tests (the Linux verdict, not the device jobs by name), Dependency review, CodeQL gate, CodeQL (actions), CodeQL (swift),
  `security / SAST · SCA · secrets`, `docs / Docs · gitleaks · workflows`, and the commit status `merge-gate` (owner, #349), which
  replaces `pr / Flow, issue, changelog`: the gate reads that check too, a red one still blocks.
- `beta (TestFlight)`, `master (App Store)`: `pr / Flow, issue, changelog` only. Never `merge-gate`: the gate does not
  judge a promotion, so the status would be missing and block it.
- `release tags (immutable)`: `v*` tags cannot be deleted or moved.

Merging a change of that file applies nothing while the secret `REPO_ADMIN_TOKEN` is missing: the `settings` job fails
and the owner applies the file by hand (`GH_TOKEN=$(gh auth token) python3 .harness/scripts/repo-settings.py --repo
francoisgn/ios-app_kadbix_oss` prints the gaps, `--apply` applies them). Applying sends the whole of every ruleset that
differs, `beta`, `master` and the tags included, and the plan does not name a rule that it removes: first read each live ruleset, and copy
into the file every rule, parameter and bypass actor to keep:

```bash
R=repos/francoisgn/ios-app_kadbix_oss
for id in $(gh api "$R/rulesets" --jq '.[].id'); do gh api "$R/rulesets/$id" --jq '{name, conditions, bypass_actors, rules}'; done
```

### The merge gate as a required status

GitHub refuses a merge into `develop` until `merge-gate` is green on the PR's head: every check green (required or
not), no conflict, an adversarial APPROVED that names the head, no open review thread, no question left in an
`Open questions` section, no `type: security` label, and the body lines
(`Closes`/`Refs`, `Claim:`, `Docs:`, `Author model: … · reviewer: …`).

| PR | What happens |
|---|---|
| Docs only | the CI is short, the gate asks the same as for code |
| Label `review: bypass`, human docs only: `README.md` at any depth and, under `docs/` at any depth, `*.md`, `*.png`, `*.jpg`, `*.jpeg`, `*.gif`, `*.webp`, `*.excalidraw`; not SVG, nor agent instruction files | no verdict needed; body lines and checks still are |
| Dependabot | red: no verdict, no body lines. The owner reads it, then comments `/merge-override <sha> <reason>` (again after each rebase: the sha changes) |
| Fork | its own runs have a read-only token and `workflow_run` does not name the PR: the status comes from a PR comment made after the CI |
| Hotfix carried to `develop` | an ordinary PR, from its own `fix/…` branch cut from `develop`, never from the `hotfix/*` one ([RELEASE.md](RELEASE.md) §Hotfix): a status belongs to a commit, so PRs that share a head share it, and the green of the `master` PR would let the `develop` one through |
| `hotfix/*` to `beta` or `master` | the status is posted for information; required there: `pr / Flow, issue, changelog` |
| `develop → beta`, `beta → master` | unchanged: `pr / Flow, issue, changelog` |

`/merge-override <sha> <reason>`, by a repository admin, turns the status green for that head only; the other required
checks still apply. The admin bypass of the ruleset (AGENTS.md §6) stays for the day the gate itself is broken.

**Status not green while everything looks done**: nothing starts the gate when a review thread is resolved, when a
verdict is given as a PR review rather than a comment, when a run of the CI is cancelled, or when GitHub had not finished
computing `mergeable` (status `error`). Any comment on the PR starts it again. To read what is missing without posting:
`python3 .harness/scripts/merge-gate.py <pr> --repo francoisgn/ios-app_kadbix_oss`, or the status's link.

### Outside the script

Set with `gh api`, outside the script (state on 2026-12-11): secret scanning + push protection, private
vulnerability reporting, Dependabot alerts + security updates, CodeQL default setup **off** (advanced workflow),
immutable releases, Actions: read-only `GITHUB_TOKEN` that cannot approve PRs, approval for first-time
contributors' fork PRs, actions pinned by SHA required.
