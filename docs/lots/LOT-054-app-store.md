# LOT-054: App Store (icon, screenshots, privacy label, review notes)

- **Module / layer:** app, docs
- **Model:** not assigned (the lot has not started)
- **Difficulty:** medium
- **Issue:** #47  ·  **Depends on:** M5 (#8)

> **State, 2026-12-16: not started, blocked.** The owner decided on 2026-12-15 that the App Store visuals are
> produced when the app is close to being submitted, not while it is a draft (`docs/DECISIONS.md`,
> `appstore.visuals_timing`). This file only records the input
> gathered early: the art direction the owner chose from mock-ups, the sizes Apple asks for, and what the lot
> will need. The other parts of the lot (icon in Icon Composer, privacy label, review notes) are untouched.

## Summary
As someone browsing the App Store, I want Kadbix's product page to show at a glance what the app does and that it
keeps my files where they are, so that I can decide to install it.

## Sources
Apple's pages, read on 2026-12-14.

| Fact | Source |
|---|---|
| Screenshot sizes, formats, 1 to 10 per device size, no alpha | [Screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications) |
| Product page header and search results asset (iOS 27+), sizes and safe areas | [Creative assets specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/creative-assets-specifications) |
| More than half of the screenshots show the app in use, per device and per language; an image may span several screenshots | [Guideline 2.3.3](https://developer.apple.com/help/app-review/guideline-reference/2-3-3-screenshots) |
| No price, URL, © or other platform in an asset; no Apple-designated recognition; short, legible, localised overlay text | [Asset best practices](https://developer.apple.com/app-store/asset-best-practices/) |
| Fictional account data, rights to everything shown | [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) 2.3.9 |
| Third-party names need permission | App Review Guidelines 5.2.1 |

## Behaviour

### Assets and sizes

| Asset | Size (px) | Apple's safe area: width × height at (x, y) | Status |
|---|---|---|---|
| iPhone screenshots (Dynamic Island, large display) | 1320 × 2868 | none | required |
| iPad 13" screenshots | 2064 × 2752 | none | required (the app runs on iPad) |
| iPhone Duo screenshots, outer / inner display | 1398 × 2034 / 2007 × 2853 | none | "made for iPhone Duo" badge; required from April 2027 with the iOS 27.1 SDK or later |
| Product page header, 21:9 | 3840 × 1646, `.png` | 1646 × 661 at (1097, 493) | optional |
| Search results asset, 3:2 | 1920 × 1280 to 3840 × 2560 | at most 2168 × 1030 at (836, 765) | optional |

All without transparency. Apple crops the header and the search asset by device and orientation: only what is
inside the safe area is sure to be seen.

### Direction chosen by the owner (2026-12-15)

Three directions were mocked up; the owner kept the "night" series, and the yellow variant for both the header
and the search results asset (`docs/DECISIONS.md`, `appstore.visuals_direction`; recorded first in a
[comment on #47](https://github.com/francoisgn/ios-app_kadbix_oss/issues/47#issuecomment-7739265869)). Layout as data: [`design/appstore/kadbix-nuit.json`](../../design/appstore/kadbix-nuit.json).

| Asset | Direction | Mock-up |
|---|---|---|
| Screenshots | Near-black background, yellow glow at the bottom, white caption with one word in the brand yellow, straight device frame, close-ups ringed in yellow | [series](../assets/screenshots/lot-054/mockup-series-fr.jpg) |
| Header | Brand yellow; giant K-Key bleeding off the left, backdrop of random strings; icon, name and tagline inside the safe area; one dark phone on the right | [header](../assets/screenshots/lot-054/mockup-header-fr.jpg) |
| Search results | Brand yellow, same backdrop and key; name, headline and one-line description on the left; generator phone with a close-up of the strength on the right | [search](../assets/screenshots/lot-054/mockup-search-fr.jpg) |

![The eight "night" screenshots of the mock-up, side by side](../assets/screenshots/lot-054/mockup-series-fr.jpg)

### Storyboard (French set)

Six of the eight images show the app in use. The table gives each image's caption; the JSON holds all the
copy, including the lines under it.

| # | Role | Caption | Screen |
|---|---|---|---|
| 1 | Brand | Kadbix · Vos clés. Vos fichiers. · « Vos coffres .kdbx sur iPhone et iPad. Libre, ouvert, sans compte. » | none (icon, name, tagline) |
| 2 | Feature | Tous vos coffres · « Épinglés en tête, triés à votre façon. » | My Vaults, dark |
| 3 | Feature | Vos fichiers restent chez vous | My Vaults with the storage place, close-up on the row |
| 4 | Feature | Mot de passe + fichier clé · « Kadbix retient l’emplacement du fichier clé, jamais son contenu. » | Unlock: two close-ups (password field, key file) |
| 5 | Feature | Copié, effacé en 1 minute | Entry detail, close-up on the copy notice |
| 6 | Feature | 137 bits. Très fort. | Generator, close-up on the value and its strength |
| 7 | Feature | Ou une phrase à retenir | Generator, passphrase |
| 8 | Statement | Rien à cacher · Code ouvert · Aucun compte · Aucun pistage · Tout est inclus | none (four claims, each with one line; icon and name) |

Header and search asset: tagline "Vos clés. Vos fichiers."; the search asset adds "Gestionnaire de mots de
passe .kdbx". Phones shown: My Vaults (header); generator with its close-up, and My Vaults beside it (search).

"Effacé en 1 minute" states the default: a copied secret leaves the clipboard after 60 seconds unless the user
changes the duration (`docs/DECISIONS.md`, `security.clipboard_lifetime`).

### Rules for the real set

- The screen shown is the real app, captured from the simulator with demo data; background, frame, caption,
  crop and close-up are free. No recreated screen.
- Captions at the top, two to seven words, legible at the size of a search thumbnail, translated in every
  language of the page and proofread image by image.
- Same messages in the same order on every device; iPad and iPhone Duo sets are retaken, never stretched.
- The mock-ups are not publishable: their captures are the 414 px wide ones of `docs/assets/screenshots/`,
  blurry at full size, with sample data (`Personal.kdbx`, `Family.kdbx`, `Work.kdbx`, `Archive 2019.kdbx`,
  `Sample Bank`, `sample.user`).

## Intended differences
None.

## Data and compatibility
None.

## Tests
To write when the lot starts. Expected: a check of every final image (exact size, no alpha), a check that the
blocks meant to be seen stay inside the safe area, and the count of in-use screenshots per device and language.
By hand, on the Mac: the captures themselves and the upload.

## Pending

All of it is part of this lot and tracked by #47; it is split into issues when the lot starts (the capture
mode is app work of its own).

| What | Why |
|---|---|
| A credible demo vault | Groups, entries and names that read as a real vault; no folder or entry named after a third party (the mock-up's frame 3 shows "iCloud Drive › KeePass") |
| A capture mode in the app, Debug only | Screen, appearance and scroll position chosen by a launch argument, demo data in memory |
| Native captures at 1320 × 2868, then iPad 13" and iPhone Duo | The mock-ups reuse low-resolution captures |
| Unlock at the default text size, passphrase generator in dark | The only unlock capture is at the largest accessibility size |
| Rendering in this repository | The mock-ups were rendered with the owner's private tooling from the JSON above; the lot decides what the repository keeps |
| AutoFill and Face ID in the storyboard | Not shipped yet |
| English set | Only French captions are written |
| Wording to check before submission | The mock-up still shows a third party's name ("KeePass", frame 3: guideline 5.2.1) and a URL ("eff.org" in the passphrase generator's footer, frame 7: Apple's asset best practices rule out website URLs). Copy close to a price is discouraged by Apple: "Libre" (frame 1), "Tout est inclus · Toutes les fonctions, pour tout le monde" (frame 8) |

## Lessons
None yet.
