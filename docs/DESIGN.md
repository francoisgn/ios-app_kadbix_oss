# Design system

How Kadbix looks and why: the rules every screen follows, and one Liquid Glass decision row per screen
([ADR 0006](adr/0006-platforms-and-design.md)). Code: `App/Kadbix/DesignSystem/`. Rules checked by
`App/KadbixTests/DesignSystemTests.swift`.

## Rules

| Rule | Source | In code |
|---|---|---|
| Liquid Glass in the functional layer (bars, floating controls), not in the content layer, **except the one primary action** | HIG [Materials](https://developer.apple.com/design/human-interface-guidelines/materials): "Don't use Liquid Glass in the content layer"; ADR 0006: one `.glassProminent` primary action per screen | Standard components (navigation bar, toolbar, `Form`, `List`) pick it up; no `glassEffect` on content. The exception: the screen's primary button is `.glassProminent` even when it sits in the content (empty state, form), because ADR 0006 makes it the one glass action |
| Glass effects on custom controls sparingly; prefer standard components | HIG [Materials](https://developer.apple.com/design/human-interface-guidelines/materials): "Use Liquid Glass effects sparingly" | No custom glass control yet |
| One prominent action per screen, the most likely one | HIG [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons): "use a button that has a prominent visual style for the most likely action in a view"; ADR 0006 | `kadbixPrimaryAction()` (`.glassProminent`); screens never use `.glassProminent` directly; at most one per screen file (test) |
| One symbol per concept, all from SF Symbols | HIG [SF Symbols](https://developer.apple.com/design/human-interface-guidelines/sf-symbols) | `KadbixSymbol`; no file of the app or its extensions spells a symbol name (test); every symbol exists on the platform (test). Open question: "Open Database" and a group both use `folder` today (owner, #30) |
| Layouts by size class and scene size, never by device | ADR 0006; HIG [Designing for iPhone Duo](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo) | From LOT-024 (adaptive root) |
| Text in the system text styles (Dynamic Type) | HIG [Typography](https://developer.apple.com/design/human-interface-guidelines/typography) | No fixed font size anywhere; largest accessibility size in every UI PR's screenshots |
| Accent colour: the brand yellow, with black labels on it; never yellow text on a light background | HIG [Color](https://developer.apple.com/design/human-interface-guidelines/color); `docs/DECISIONS.md` brand.colors | `AccentColor` light `#FFB703`, dark `#FFCB2E` (the icon's yellows); `kadbixPrimaryAction()` sets a black label |

## App icon

`App/Kadbix/Assets.xcassets/AppIcon.appiconset`: the K-Key concept (`docs/DECISIONS.md` brand.icon) in its three
appearances (asset-catalog `luminosity` appearances, format of Xcode 27.2's own app template), 1024 × 1024, opaque,
full-bleed: rendered from `docs/assets/icon/*.svg` without their preview mask (the system masks the icon).

| Appearance | Background | K-Key |
|---|---|---|
| Any (light) | brand yellow gradient | dark glass |
| Dark | near black | **yellow** glass: the light icon inverted (owner, 2026-12-03) |
| Tinted | dark grey | light grey glass: iOS recolours it with the user's tint, so it stays neutral |

The K-Key is **glass, not flat** (owner, 2026-12-03): 90 % opaque so the background shows through, a vertical
gradient, a soft drop shadow for depth and a specular highlight from the upper left: one gradient painted through the key's shape (the strokes
form a mask), so it has no edge and cannot add up where strokes overlap.

A second, lighter **glass layer surrounds the whole K-Key** (owner, 2026-12-08, #116; it used to be a halo behind the
bow only): the key's silhouette widened by 44 px, the bow as a full disc so the layer also covers its hole, filled
with a 14 to 20 % tint of the key's colour and edged by a 4 px lit rim, brighter at the upper left. Like the
highlight, it is one rect painted through a mask of the widened strokes, so it has a single opacity where strokes
meet. Before/after and small sizes (180, 120, 87, 58 px): `docs/assets/screenshots/logo-116/`. The social preview
(`docs/assets/social-preview.svg`) embeds the light icon. The PNGs are rendered from the SVGs with headless
Chromium (SVG masks and filters as a browser draws them); `AppIcon*.png` are the same renders without the
`mask-preview` clip and without alpha.

The Liquid Glass layered icon (`.icon`, Icon Composer: real-time
specular, clear look) needs the Icon Composer app: pending (#30), see HIG
[App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons).

## Screens

| Screen | Glass (functional layer) | Content layer | Primary action | Decision | HIG |
|---|---|---|---|---|---|
| My Vaults (`MyVaultsView`, home) | Navigation bar, toolbar ("Open Vault", sort menu) | `List`: pinned section, other vaults; rows with storage, place, dates, size, state; empty state | "Open Vault", `.glassProminent` in the empty state only (the exception above); with vaults, the toolbar button | Kept standard; swipe and context menus for pin, hide, check, locate, remove; the check state is a symbol + VoiceOver label, colour never alone | [Lists and tables](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables), [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars) |
| Unlock (`UnlockView`) | Navigation bar, toolbar | `Form` with the password field | "Unlock", `.glassProminent` in the form (the exception above) | Kept standard, one glass action; "Cancel" while opening is a plain button | [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons), [Text fields](https://developer.apple.com/design/human-interface-guidelines/text-fields) |
| Vault outline (`DatabaseOutlineView`) | Navigation bar, toolbar ("Lock") | `List` with expandable groups | none (browsing screen) | Kept standard; search and adaptive root arrive with LOT-024 | [Lists and tables](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables), [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars) |
| Generator (`GeneratorView`, sheet from My Vaults' toolbar; later from the entry editor, #39) | Navigation bar ("Close"), the primary action pinned at the bottom | `Form`: value, strength (words + bits + bar), Regenerate; type (password / passphrase); length or words; groups or separator, capitals, digit | "Copy" (local-only pasteboard entry that expires) or "Use Password" from the editor, `.glassProminent` | The value is masked while the app is not active (app switcher snapshot); the last character group cannot be switched off (footer says why); strength in words, colour never alone | [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons), [Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets) |
| AutoFill (placeholder) | — | — | — | No UI yet (LOT-030) | — |

iPhone Duo (ADR 0006): today's screens are single-column; the simulator renders them unchanged. Folded/unfolded
screenshots and the fold handoff come with the adaptive root (LOT-024), where the layout depends on them. Seen on the
iPhone Duo simulator (unfolded size): the outline list leaves a wider margin on the right than on the left
(`docs/assets/screenshots/lot-021/duo-opened-light.png`, rendered in the app window, not a device): to check in LOT-024.

## Password strength

Project thresholds (#97; a project choice, not an owner decision), on the exact entropy the generator computes from its
options (`PasswordStrength` in KDBXKit, vectors in `Fixtures/vectors/generator.json`):

| Label (EN / FR) | Entropy |
|---|---|
| Weak / Faible | under 40 bits |
| Fair / Moyen | 40 to under 60 bits |
| Strong / Fort | 60 to under 80 bits |
| Very Strong / Très fort | 80 bits and more |

The label is always written next to the bar: colour never carries it alone.
