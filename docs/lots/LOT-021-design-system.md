# LOT-021: Design system skeleton and app icon

- **Module / layer:** app
- **Model:** kadbix.mac.opus (author, Mac session) → another model for the adversarial review
- **Difficulty:** medium
- **Issue:** #30  ·  **Depends on:** LOT-020 (#29, merged)

## Summary
Every M3 screen needs the same rules (Liquid Glass only in the functional layer, one prominent action, one symbol per
concept, Dynamic Type) in one place, checked by tests, and the app needs its icon before the first TestFlight build.

## Sources
- HIG [Materials](https://developer.apple.com/design/human-interface-guidelines/materials) ("Don't use Liquid Glass
  in the content layer", "Use Liquid Glass effects sparingly"), [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons)
  (prominent style for the most likely action), [App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons):
  quotes read on 2026-12-03 from the HIG's JSON (`developer.apple.com/tutorials/data/design/human-interface-guidelines/<page>.json`).
- Asset-catalog icon appearances (`luminosity`: `dark`, `tinted`): Xcode 27.2 template
  `Templates/Project Templates/MultiPlatform/Application/iOS Foveated Streaming App.xctemplate/Assets.xcassets/AppIcon.appiconset/Contents.json`.
- ADR 0006, `docs/DECISIONS.md` brand.icon.

## Behaviour
- `App/Kadbix/DesignSystem/`: `KadbixSymbol` (every SF Symbol of the app, by concept), `kadbixPrimaryAction()`
  (`.glassProminent`, one per screen). The three screens use them.
- `docs/DESIGN.md`: rules with their sources, the icon, one Liquid Glass decision row per screen.
- App icon: any, dark (yellow key on black, the light one inverted) and tinted, 1024 × 1024 opaque full-bleed PNGs
  rendered from `docs/assets/icon/*.svg` without the preview mask (Quick Look rendering, then alpha dropped with Core
  Graphics). The K-Key is glass (owner, 2026-12-03): 90 % opaque, gradient, drop shadow, masked specular highlight;
  the SVG sources and their previews carry the same look.

## Intended differences
No spacing or typography tokens: the system text styles and standard components cover today's screens; tokens come
when a screen needs one (no speculative code). Accent colour stays the system default (brand yellow under white labels
fails contrast): owner decision.

## Data and compatibility
None.

## Tests
`App/KadbixTests/DesignSystemTests.swift`: every `KadbixSymbol` resolves (`UIImage(systemName:)`, `NSImage` on macOS);
every Swift file of every target folder under `App/` (tests, project and `Config` excepted) at any depth, except
`DesignSystem/`, passes only `KadbixSymbol.` to `systemImage:`, `systemName:`, `systemSymbolName:` and no prominent style (`[Pp]rominent`), and at most one
`kadbixPrimaryAction()` (any spacing); the scan provably covers the screens, the entry point and the extension; the
bundle carries `AppIcon`; `Contents.json` has the any, dark and tinted entries with their files. Seen red: the source
rules before the screens moved; review round 1's mutations (a sub-folder file, a symbol on two lines,
`.borderedProminent`, `kadbixPrimaryAction ()` twice); `appIcon` without the images; `appIconAppearances` without the
tinted entry.
By hand: screenshots of the real views rendered in the app window (the harness is local, not committed; the images
are in `docs/assets/screenshots/lot-021/`), iPhone 17, iPhone Duo and iPad
Air 11-inch (M4), light, dark and the largest accessibility text size.

## Pending
- Icon Composer `.icon` (Liquid Glass layers, clear look): needs the Icon Composer app (GUI); owner (#30).
- Brand accent colour: owner (#30).
- Size-class layouts and the iPhone Duo rows: LOT-024.

## Lessons
- `swift script.swift` (interpreter) crashes on AppKit drawing on this Mac; compile with `swiftc`. `NSImage` does not
  decode these SVGs; Quick Look (`qlmanage -t -s 1024`) renders them.
