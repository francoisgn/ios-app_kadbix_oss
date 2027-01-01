# LOT-054: App Store (icon, screenshots, privacy label, review notes)

- **Module / layer:** app, docs
- **Model:** Claude Opus 5.6 → a different model (reviewer named on the PR)
- **Difficulty:** medium
- **Issue:** #47  ·  **Depends on:** M5 (#8) for the submission itself

> **State, 2027-01-01: listing sent to App Store Connect, version 1.0, not submitted.** The owner read it and agreed to
> the sending on 2027-01-01. Online in English and French: texts (read back), 48 screenshots (compared with the local
> files), header, search results asset. Not sent: the previews, placed by hand; the support and privacy addresses, whose
> pages answer 404. The captures show `develop` 9d1206e: take them again from the build that is submitted. The icon in Icon Composer, the
> privacy label and the review notes are not started.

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
| iPhone Duo screenshots, outer / inner display | 1398 × 2034 / 2853 × 2007 (landscape; Apple also takes 2007 × 2853) | none | "made for iPhone Duo" badge; required from April 2027 with the iOS 27.1 SDK or later |
| Product page header, 21:9 | 3840 × 1646, `.png` | 1646 × 661 at (1097, 493) | optional |
| Search results asset, 3:2 | 1920 × 1280 to 3840 × 2560 | at most 2168 × 1030 at (836, 765) | optional |

All without transparency. Apple crops the header and the search asset by device and orientation: only what is
inside the safe area is sure to be seen.

### Direction chosen by the owner (2026-12-15)

Three directions were mocked up; the owner kept the "night" series, and the yellow variant for both the header
and the search results asset (`docs/DECISIONS.md`, `appstore.visuals_direction`; recorded first in a
[comment on #47](https://github.com/francoisgn/ios-app_kadbix_oss/issues/47#issuecomment-7739265869)). Captions and layout: [`design/appstore/layout.py`](../../design/appstore/layout.py).

| Asset | Direction | Mock-up |
|---|---|---|
| Screenshots | Near-black background, yellow glow at the bottom, white caption with one word in the brand yellow, straight device frame, close-ups ringed in yellow | [series](../assets/screenshots/lot-054/mockup-series-fr.jpg) |
| Header | Brand yellow; giant K-Key bleeding off the left, backdrop of random strings; icon, name and tagline inside the safe area; one dark phone on the right | [header](../assets/screenshots/lot-054/mockup-header-fr.jpg) |
| Search results | Brand yellow, same backdrop and key; name, headline and one-line description on the left; generator phone with a close-up of the strength on the right | [search](../assets/screenshots/lot-054/mockup-search-fr.jpg) |

![The eight "night" screenshots of the mock-up, side by side](../assets/screenshots/lot-054/mockup-series-fr.jpg)

### Storyboard

Eight images, the same on iPhone, iPad 13" and iPhone Duo (open, landscape). Six show the app in use.

| # | Role | English | French | Screen |
|---|---|---|---|---|
| 1 | Brand | Kadbix · Your keys. Your files. | Kadbix · Vos clés. Vos fichiers. | none |
| 2 | Feature | All your vaults | Tous vos coffres | My Vaults |
| 3 | Feature | Your files stay where they are | Vos fichiers restent chez vous | My Vaults, close-up on a row |
| 4 | Feature | Password + key file | Mot de passe + fichier clé | Unlock, two close-ups; the keyboard fades out |
| 5 | Feature | Copied, cleared in 1 minute | Copié, effacé en 1 minute | Entry, close-up on the password and its one-time code |
| 6 | Feature | 137 bits. Very strong. | 137 bits. Très fort. | Generator, close-up on the strength |
| 7 | Feature | Or a phrase to remember | Ou une phrase à retenir | Generator, passphrase |
| 8 | Statement | Nothing to hide: open source, no account, no tracking, checked saves | Rien à cacher : code ouvert, aucun compte, aucun pistage, vérifié et sauvegardé | none |

Changed from the mock-up: no storage service's name nor website address on screen (screen 6 names the bodies whose texts the presets follow: ANSSI, NIST, CCCS, and LAPS, WPA2), and no wording close to a price ("Libre",
"Tout est inclus").

Previews: one visit of 15 to 30 s, filmed in real time on the simulator, per language, for iPhone and iPad: open a vault,
copy a password next to its one-time code, make a password and a passphrase.

Header and search asset: tagline "Vos clés. Vos fichiers."; the search asset adds "KDBX password manager" / « Gestionnaire de mots
de passe KDBX ». Phones shown: My Vaults (header); generator with its close-up, and My Vaults beside it (search).

"Effacé en 1 minute" states the default: a copied secret leaves the clipboard after 60 seconds unless the user
changes the duration (`docs/DECISIONS.md`, `security.clipboard_lifetime`).

### Rules for the real set

- The screen shown is the real app, captured from the simulator with demo data; background, frame, caption,
  crop and close-up are free. No recreated screen.
- Captions at the top, two to seven words, legible at the size of a search thumbnail, translated in every
  language of the page and proofread image by image.
- Same messages in the same order on every device; iPad and iPhone Duo sets are retaken, never stretched.
- The mock-ups above are not publishable: their captures are the 414 px wide ones of `docs/assets/screenshots/`,
  blurry at full size, with sample data (`Personal.kdbx`, `Family.kdbx`, `Work.kdbx`, `Archive 2019.kdbx`,
  `Sample Bank`, `sample.user`).

## Intended differences
None.

## Data and compatibility
None.

## Tests
`scripts/tests/test_appstore_layout.py`: a close-up shows the list cell that holds its element, over the place it comes
from; both languages fill the same captions; every set is built; the listing texts
fill the same fields in both languages, within Apple's limits. That the two languages say the same thing is read by a person. The renderer stops on a size that is not Apple's, on text outside a safe area,
and when half or fewer of the screenshots show the app. The texts pass the owner's `fiche-check`. By hand: every final
image opened at full size.

## Pending

| What | Why |
|---|---|
| New captures from the submitted build | The screens may change until then |
| Listing texts read again against the submitted build | The texts sent say what `develop` did on 2026-12-31. #376 was merged on 2027-01-01: the line "does not create a vault" goes, here and in App Store Connect, with the next sending |
| Support and privacy pages online | Apple requires both addresses; `fiche.<locale>.json` leaves them empty until they answer |
| A capture mode in the app, or the capture driver in this repository | The captures are driven from outside the app by a UI test project kept in the agent's work folder |
| Other languages | After #315 |
| AutoFill and Face ID in the storyboard | AutoFill is not shipped; Face ID needs an enrolled simulator |
| Icon in Icon Composer, privacy label, review notes | Other parts of this lot |

## Lessons
None yet.
