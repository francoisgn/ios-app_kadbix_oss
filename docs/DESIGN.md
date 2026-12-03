# Design system

How Kadbix looks and why: the rules every screen follows, and one Liquid Glass decision row per screen
([ADR 0006](adr/0006-platforms-and-design.md)). Code: `App/Kadbix/DesignSystem/`. Rules checked by
`App/KadbixTests/DesignSystemTests.swift`.

## Rules

| Rule | Source | In code |
|---|---|---|
| Liquid Glass only in the functional layer (bars, floating controls), never in the content layer | HIG [Materials](https://developer.apple.com/design/human-interface-guidelines/materials): "Don't use Liquid Glass in the content layer" | Standard components only (navigation bar, toolbar, `Form`, `List`) pick it up; no `glassEffect` on content |
| Glass effects on custom controls sparingly; prefer standard components | HIG [Materials](https://developer.apple.com/design/human-interface-guidelines/materials): "Use Liquid Glass effects sparingly" | No custom glass control yet |
| One prominent action per screen, the most likely one | HIG [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons): "use a button that has a prominent visual style for the most likely action in a view"; ADR 0006 | `kadbixPrimaryAction()` (`.glassProminent`); screens never use `.glassProminent` directly; at most one per screen file (test) |
| One symbol per concept, all from SF Symbols | — (project rule) | `KadbixSymbol`; screens never spell a symbol name (test); every symbol exists on the platform (test) |
| Layouts by size class and scene size, never by device | ADR 0006; HIG [Designing for iPhone Duo](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo) | From LOT-024 (adaptive root) |
| Text in the system text styles (Dynamic Type) | HIG [Typography](https://developer.apple.com/design/human-interface-guidelines/typography) | No fixed font size anywhere; largest accessibility size in every UI PR's screenshots |
| Accent colour: the system default for now | HIG [Color](https://developer.apple.com/design/human-interface-guidelines/color) | `AccentColor` left unset: the brand yellow (`docs/assets/icon`) under white labels fails contrast; brand accent is an owner decision (#30) |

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
gradient, a soft drop shadow for depth and a specular highlight from the upper left, faded by a mask so it has no edge
and does not add up where strokes overlap. The Liquid Glass layered icon (`.icon`, Icon Composer: real-time
specular, clear look) needs the Icon Composer app: pending (#30), see HIG
[App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons).

## Screens

| Screen | Glass (functional layer) | Content layer | Primary action | Decision |
|---|---|---|---|---|
| No database (`RootView`, empty state) | Navigation bar, toolbar button "Open Database" (standard) | `ContentUnavailableView` | "Open Database" in the empty state | Kept standard: nothing custom |
| Unlock (`UnlockView`) | Navigation bar, toolbar | `Form` with the password field | "Unlock" | Kept standard; "Cancel" while opening is a plain button, not prominent |
| Database outline (`DatabaseOutlineView`) | Navigation bar, toolbar ("Open Database", "Lock") | `List` with expandable groups | none (browsing screen) | Kept standard; search and adaptive root arrive with LOT-024 |
| AutoFill (placeholder) | — | — | — | No UI yet (LOT-030) |
