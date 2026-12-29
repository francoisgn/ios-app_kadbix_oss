# Translations ready for strings that are not in the app yet

`strings.json`: by pull request, English text, then its translation in each language. When the pull request lands and `develop` is
merged here, copy its strings into `docs/l10n/<language>.json`, run `python3 scripts/translations.py apply`, and delete them from
this file. Delete the folder when it is empty, before #315 is merged.

The strings of #278 (branch `fix/one-vault-per-window`, 4 of them) are not translated yet.

Trap: git can merge `Localizable.xcstrings` with no conflict and still write keys twice. After each merge, take the catalogue of
`develop`, add this branch's own keys, then `apply`; `check --strict --applied` must pass.
