# Release: from GitHub to TestFlight and the App Store

**TL;DR**
- Work goes into `develop` (integration, default branch). The owner also builds `develop` from Xcode for quick
  tests on his devices.
- Merging into `beta` ships a test build to TestFlight (Xcode Cloud).
- Merging into `master` will publish on the App Store (later: M6, no workflow yet).

Branch model A of the harness ([BRANCHING-RELEASE](../.harness/docs/BRANCHING-RELEASE.md) §Model A; decision
`git.branch_model` in [DECISIONS.md](DECISIONS.md), #174):

```
lot/*, fix/*, feat/*, chore/*, docs/*, dependabot/*  ──PR, squash──▶  develop  ──PR, merge commit──▶  beta  ──PR, merge commit──▶  master
                                                        integration       TestFlight (Xcode Cloud)       App Store
hotfix/* (from master) ──PR──▶ master, then carried to beta and develop
```

## 1. Who does what

| Step | Where | Automatic? |
|---|---|---|
| Work branch → PR to `develop`, squash merge (green checks, conversations resolved) | GitHub | ✋ author, AGENTS.md §8 |
| Quick build of `develop` on a device | Xcode on the Mac (`Local.xcconfig`, automatic signing) | ✋ owner |
| PR `develop → beta`, **merge commit** | GitHub | ✋ owner |
| Build, sign, upload to TestFlight | Xcode Cloud, workflow **TestFlight (beta)** | 🤖 on push to `beta` |
| Build number | Xcode Cloud | 🤖 |
| Distribution to the internal group | TestFlight, internal group with automatic distribution | 🤖 |
| Install and test on iPhone and iPad | TestFlight app | ✋ owner |
| PR `beta → master`, **merge commit**; `master` is only the promotion of `beta` | GitHub | ✋ owner |
| Build and submit for the App Store, tag `vX.Y.Z` | not set up yet (M6) | ⬜ later |

Guardrails:
- Rulesets (`.github/repo-settings.json`): on all three branches, PR required, no force-push, no deletion (admin
  bypass through a PR only, AGENTS.md §6). `develop`: squash only, linear history, required checks = every job of
  a ready PR and the `merge-gate` status ([CI.md](CI.md)). `beta` and `master`: merge commit only, so the histories stay identical from one
  branch to the next; required check = the branch-flow guard below, nothing is re-tested on a promotion. Tags `v*`
  cannot be deleted or moved.
- `harness-pr.yml` › `pr` (pr-hygiene, `flow`): a PR to `beta` must come from `develop` or `hotfix/*`, a PR to `master`
  from `beta` or `hotfix/*`; anything else fails (required check `pr / Flow, issue, changelog`). Towards `develop`, nothing is enforced automatically.
- Signing secrets stay with Apple: Xcode Cloud holds the distribution certificate and profiles. GitHub holds none,
  and the GitHub CI builds unsigned (`CODE_SIGNING_ALLOWED=NO`).

## 2. One-time setup (owner, Apple side)

✅ done, ⬜ to do. Status on 2026-12-11.

### ✅ 2.1 Apple Developer Program
Paid account, team `6CG7VUW5Q9`: TestFlight, App Store, Xcode Cloud (25 h/month included).

### ⬜ 2.2 App Store Connect: the app record
**Apps → + → New App**: platform iOS, bundle id `app.kadbix` (decision `app.bundle_id`), SKU of your choice. The
App IDs `app.kadbix` and `app.kadbix.AutoFill` (capability *AutoFill Credential Provider*) are registered by Xcode
with automatic signing, or on developer.apple.com. Record being created by the owner. Until M4 the archive holds
`app.kadbix` alone: Xcode still builds the AutoFill target, but one line of `App/Config/Kadbix.xcconfig` leaves it out.

### ⬜ 2.3 TestFlight: internal group
**Apps → Kadbix → TestFlight → Internal Testing → +**: one group, **Enable automatic distribution** ticked, the owner as
tester. Internal testers get builds without Apple's review.

### ⬜ 2.4 Xcode Cloud: workflow "TestFlight (beta)"
From Xcode: Report Navigator (⌘9) → **Cloud** tab → Xcode Cloud assistant (grant access to the GitHub repository),
then **Edit Workflow**:

| Section | Setting |
|---|---|
| General | Name `TestFlight (beta)`, repository `francoisgn/ios-app_kadbix_oss`, `App/Kadbix.xcodeproj` |
| Environment | Xcode *Latest Release*, macOS *Latest Release* |
| Start Conditions › Branch Changes | *Custom Branches*: `beta` only; *Auto-cancel Builds* ticked |
| Start Conditions › Manual Start | *Any Branch* |
| Actions › Archive – iOS | Scheme `Kadbix`, Distribution Preparation **App Store Connect** |
| Post-Actions | none (the group's automatic distribution is enough) |

Watch points:
- `DEVELOPMENT_TEAM = 6CG7VUW5Q9` is set in `App/Config/Kadbix.xcconfig` (owner, 2026-12-11) so Xcode Cloud can
  archive; a team id is not a secret. A fork overrides it in the git-ignored `App/Config/Local.xcconfig`.
- Manual start from App Store Connect: the branch list is empty while the **My items** filter is ticked (commits
  are signed with the GitHub `noreply` address, which Apple does not link to the account). Untick it.

### ⬜ 2.5 App Store release (`master`), later
At M6: a second Xcode Cloud workflow on `master` and the submission (as in the owner's other apps: workflow
**Public Release** plus a `release.yml` with an App Store Connect API key). Not before the store listing exists.

## 3. Day to day

### Test build (TestFlight)
1. On `develop`: everything that should ship is merged, the version is set by a "Version" PR
   (CONVENTIONS §Version) that also writes its What's New notes in `App/Kadbix/Model/ReleaseNotes.swift` (a test fails
   without them), the Mac build is green.
2. PR `develop → beta`, **Create a merge commit**.
3. Xcode Cloud builds (≈ 15 min), Apple processes the build (10 to 30 min), the internal group gets it.

### New iOS version
With **one** preferred language on the device, open Settings › Apps › Kadbix: the **Language** row must be there, and a
choice must change Kadbix at its next launch. The row depends on `UIPrefersShowingLanguageSettings`
(`App/Config/Info.plist`), which Apple does not document (#303): a new iOS may ignore it without notice, and no test can
see that. The popup of the Languages screen sends the user there.

### Hotfix
1. `hotfix/<subject>` from `master`, PR to `master` (the flow allows it).
2. Carry the fix over to `beta`: a PR from the same branch (`master → beta` is not in the flow). The merge deletes the
   head branch (`delete_branch_on_merge`): open this PR before merging the `master` one, or cherry-pick the fix into a
   new `hotfix/<subject>-beta` branch.
3. Carry it over to `develop`: cherry-pick the fix into an ordinary `fix/<subject>-carry` branch, cut from `develop`. Never a PR from the
   `master` or `beta` one's branch: the `merge-gate` status belongs to the commit, so that PR would go through on the
   other's review ([CI.md](CI.md)).
