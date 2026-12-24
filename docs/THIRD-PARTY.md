# Third-party content

Content Kadbix ships that the project did not write. Each item is taken as published, pinned by its SHA-256, and
credited in the app where it is used (the EFF list in the generator's passphrase footer) and in Settings › About
(#198). The project does not maintain or edit it (docs/DECISIONS.md
`audit.common_passwords`, `generator.wordlist`). No third-party **code** is in the app (ADR 0003).

| Item | Used for | Source | Licence | File | SHA-256 |
|---|---|---|---|---|---|
| EFF large word list (7,776 words) | Passphrases (#97) | https://www.eff.org/files/2016/07/18/eff_large_wordlist.txt, from https://www.eff.org/deeplinks/2016/07/new-wordlists-random-passphrases ("based off of data collected by Ghent University's Center for Reading Research") | No list-specific licence; EFF's site-wide notice (https://www.eff.org/copyright): original material under Creative Commons Attribution 4.0 (the same page's badge points to 3.0 US) | `Packages/KDBXKit/Sources/KDBXKit/Resources/eff_large_wordlist.txt` | `addd35536511597a02fa0a9ff1e5284677b8883b83e986e43f15a3db996b903e` |

Credit line (generator footer and Settings › About, the same string): "Words from the EFF large word list (eff.org, CC BY 4.0)."

## In the repository only, not in the app

| Item | Used for | Source | Licence | File | SHA-256 |
|---|---|---|---|---|---|
| Inter, variable font (weight), Latin subset | Text of the README banner | npm package `@fontsource-variable/inter` 5.3.2, `files/inter-latin-wght-normal.woff2`; the font: https://github.com/rsms/inter | SIL Open Font License 1.1, text in `docs/assets/Inter-OFL.txt` | embedded in `docs/assets/header.svg` (base64) | `7607354f1c7c3affaa83d5efbc70b35528d5f4a9d2976f5537c21a5ffc9caa90` (the decoded woff2) |
