# Contributing to Kadbix

**Contributions welcome**, from humans and from coding agents, on the same path. Kadbix exists because password
managers should be free, open and boring to trust; every review, test on a device, translation or bug report helps.

Ways to help, from the lightest:
- ⭐ try the TestFlight build when it opens, report what breaks (issue form "Bug");
- 🔎 join an [open issue](https://github.com/francoisgn/ios-app_kadbix_oss/issues): a reproduction, a device or
  cloud provider test, a question on the spec;
- 🌍 correct a translation or add a language ([Translations](#translations));
- 🧪 review a PR labelled `needs: review` (a different model or a human);
- 🛠 take an issue labelled [`external: ready`](https://github.com/francoisgn/ios-app_kadbix_oss/issues?q=is%3Aissue+is%3Aopen+label%3A%22external%3A+ready%22).

Coding agents: start with [docs/agents/EXTERNAL-AGENTS.md](docs/agents/EXTERNAL-AGENTS.md).

## From an issue to a merge

1. **Issue first** (search duplicates): the intent, error cases, definition of done. A small fix may skip it with
   `Direct-PR: <reason>` in the PR.
2. **Claim**: comment `/claim <your-id>` and a 3–5 bullet plan. First claim wins; do not take over a claimed issue.
3. **Branch** from `develop`, the default branch (`lot/…`, `fix/…`, `feat/…`, `chore/…`, `docs/…`); without write
   access, from your fork. PRs go to `develop`; `beta` and `master` only take the owner's releases
   ([docs/RELEASE.md](docs/RELEASE.md)).
4. **TDD**: the test first, seen failing, then the code. Locally:
   ```bash
   swift test --package-path Packages/KDBXKit      # engine, Linux or Mac
   swiftlint lint --strict                          # style
   scripts/local-check.sh                           # what CI runs on Linux
   ```
   Commit hooks: `pre-commit install` once per clone (needs [pre-commit](https://pre-commit.com)); each commit then
   checks YAML/JSON, merge markers, large files, private keys, ShellCheck, Ruff, gitleaks and SwiftLint at CI's
   versions, and runs the tests of the CI scripts (`scripts/tests/`) (`.pre-commit-config.yaml`).
   `pre-commit run --all-files` runs them on everything; CI replays them.
   The SwiftLint hook builds SwiftLint from source on its first run: it needs a Swift toolchain and takes minutes.
   Without a toolchain, skip that hook only (`SKIP=swiftlint git commit …`); CI still runs SwiftLint.
5. **Draft PR** from the first push (template), `Closes #N`, `Claim:`, tests, `Docs:` line. Commits signed off
   (`git commit -s`, [DCO](https://developercertificate.org/)).
6. **Review by another model or a human**, posted on the PR; then **Ready for review**: the macOS CI and
   CodeRabbit run. Fix or answer every finding, then resolve the conversation.
7. **Merge** into `develop`: squash, when the checks are green and every conversation is resolved. PRs from outside the
   maintainers are labelled `third-party` and merged by the owner.

## Translations

Kadbix is in French, English, Spanish, Simplified Chinese, Hindi and Arabic. The developer speaks French natively and
English well, none of the others: a correction from someone who speaks the language is worth a lot, even one word.

- French and English are in [`Localizable.xcstrings`](App/Kadbix/Localizable.xcstrings) (Xcode opens it as a table); the
  other languages in one file each, [docs/l10n](docs/l10n/README.md), with the glossary and how to add a language.
- No GitHub account: write to kadbix@francois-g.com with the sentence you saw and the one you would write.
- Say it as a native speaker would in an iPhone app, not word for word; keep `%@` (a name or a number goes there).

## Rules that matter most here

- **Clean room**: implement from [docs/specs](docs/specs/README.md), never from another KeePass client's code
  ([ADR 0002](docs/adr/0002-clean-room.md)).
- **No real database, password or key file** anywhere. Security problems: [SECURITY.md](SECURITY.md), never an issue.
- **No duplicated logic, no new dependency** without an ADR.
- UI changes come with iPhone, iPad and iPhone Duo screenshots, light and dark.

## License

By contributing you agree your contribution is licensed under the [MPL-2.0](LICENSE). The name and logo are covered
by [TRADEMARK.md](TRADEMARK.md). Be kind: [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).
