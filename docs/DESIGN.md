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
| Toolbar symbols at the system's default size, the same on every screen (replaces F9's "larger", #131) | `docs/DECISIONS.md` ui.toolbar_symbol_size (owner, #222) | Every toolbar button or menu is built from its title (`Button(_:systemImage:)`, `Menu(_:systemImage:)`, or a text-only `Button(_:)`): no custom label, no other view than the test's allow-list, and no sizing modifier (`.font`, `.fontWeight`, `.imageScale`, `.controlSize`, `.dynamicTypeSize`, `.scaleEffect`, `.frame`, `.environment`, button, label or menu style…) in a toolbar or on it. Toolbars are written `.toolbar { … }` only (no `.toolbar(id:)`, `ToolbarContentBuilder` or `navigationBarItems`) so the test reads them all. The title is also what VoiceOver reads |
| Layouts by size class and scene size, never by device | ADR 0006; HIG [Designing for iPhone Duo](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo) | From LOT-024 (adaptive root) |
| Text in the system text styles (Dynamic Type) | HIG [Typography](https://developer.apple.com/design/human-interface-guidelines/typography) | No fixed font size anywhere; largest accessibility size in every UI PR's screenshots |
| Accent colour: the brand yellow, with black labels on it; never yellow text on a light background | HIG [Color](https://developer.apple.com/design/human-interface-guidelines/color); `docs/DECISIONS.md` brand.colors | `AccentColor` light `#FFB703`, dark `#FFCB2E` (the icon's yellows); `kadbixPrimaryAction()` sets a black label |
| Icon buttons on a card (an entry field's copy and eye buttons, detail and editor) draw their symbol in the neutral label colour, never the brand yellow, with no capsule, on a hit area of at least 44 × 44 pt; the symbol reaches 4.5:1 on the card (WCAG 2.2 SC 1.4.11 asks 3:1 for non-text; the project aims higher) | `docs/DECISIONS.md` brand.colors; owner feedback F34 (#228): yellow on the grey `.bordered` capsule, on the filled-field card, read at about 1.4:1; HIG [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons) (hit region of at least 44x44 pt) | `CardIconButtonStyle` (`EntryValueControls.swift`): `.primary` (black in light, white in dark): 16.7:1 on the filled card in light (white 0.90), 12.6:1 in dark (white 0.20); the secondary label colour would be about 3.1:1 in light; the editor's Generate Password button too. Pressed, the symbol is at 40 % opacity: about 2.8:1 in light and 3.4:1 in dark, for the press only; disabled, 30 % (inactive controls are exempt from WCAG 2.2 SC 1.4.11). Every other `.bordered` / `.borderless` button of the app sets `.foregroundStyle(.primary)` right after its style (the generator's Regenerate and Copy, the editor's Clear), and none is `.borderedProminent` (the prominent action is `kadbixPrimaryAction()`); in the entry editor and detail, a default-style button in a row does the same (Add Field, the value's tap). Tests: `EntryButtonContrastTests`: the bordered / borderless sweep covers every app source; the classification of every button covers the entry editor, entry detail and group editor. System-drawn controls (toolbar, alert and menu buttons, swipe actions, disclosure chevrons, the compact date picker) are not covered by tests: the Mac screenshots check them |
| Adjustable controls next to a strength verdict (the generator's length slider and switches) take one tint that never depends on the strength: dark grey in light mode, the brand yellow in dark mode; never a strength colour (red, orange, green), and the strength meter never takes the brand yellow nor this tint at any level (a meter that turns yellow reads as a warning) | `docs/DECISIONS.md` generator.control_tint (#230, replaces #221's system blue); WCAG 2.2 SC 1.4.11 (non-text contrast ≥ 3:1); HIG [Color](https://developer.apple.com/design/human-interface-guidelines/color) for the system grays | `ControlTint` colour set: light `#3A3A3C`, dark `#FFCB2E`, Increase Contrast light `#1C1C1E`, dark `#FFCB2E`. `ControlTint.color` / `kadbixControlTint()` for SwiftUI, `ControlTint.uiColor` as the slider's UIKit `tintColor`; every generator switch goes through one helper that applies it. Also the check mark of Settings' inline reveal picker (#167): a selection glyph on a white row, where the brand yellow would read at about 1.75:1. Contrast against the tracks, taking the HIG system grays as stand-ins (Apple does not document the off-switch and empty-slider track colours: measure them on the device): light `#3A3A3C` ≥ 5.1:1 up to systemGray3 accessible `#AEAEB2`, 11.3:1 on white; Increase Contrast `#1C1C1E` ≥ 7.7:1; dark `#FFCB2E` ≥ 4.98:1 up to systemGray3 dark accessible `#545456`, 11.2:1 on `#1C1C1E`, falling under 3:1 only against a track as light as systemGray2 dark accessible `#7C7C80` (2.7:1). The slider's white thumb on the dark-mode yellow fill, and the switches' white knob on their yellow on-track: 1.52:1 (the system green switches gave 2.02:1); both are also set apart by their shadow and position, to check on the device. Hue: yellow 45°, the meter's fair orange in dark mode 28° (`#FF9230`), 26° with Increase Contrast (`#FFA056`): close, to check on the device (tests: `GeneratorDesignTests`, `GeneratorSliderTests`) |

## App icon

`App/Kadbix/Assets.xcassets/AppIcon.appiconset`: the K-Key concept (`docs/DECISIONS.md` brand.icon) in its three
appearances (asset-catalog `luminosity` appearances, format of Xcode 27.2's own app template), 1024 × 1024, opaque,
full-bleed: rendered from `docs/assets/icon/*.svg` without their preview mask (the system masks the icon).

| Appearance | Background | K-Key |
|---|---|---|
| Any (light) | brand yellow gradient | dark glass |
| Dark | near black | **yellow** glass: the light icon inverted (owner, 2026-12-03) |
| Tinted | dark grey | light grey glass: iOS recolours it with the user's tint, so it stays neutral |

The K-Key is **glass, not flat** (owner, 2026-12-03, `docs/DECISIONS.md` brand.icon_style), **tilted 45° clockwise
and built of three stacked glass planes** (owner, 2026-12-08, brand.icon_tilt_layers, #116):

- **Tilt.** The key and its glass plate turn 45° clockwise around the icon centre, then move by (40, −19) px so
  the plate's bounding box is centred horizontally (162 px each side); vertically it sits 82 px from the top
  and 70 px from the bottom. Nothing is scaled; the plate stays 70 px or more from the edge and
  from the corner mask. At 45° the mark reads as a key before it reads as a letter k, most of all at 58 px: the
  owner's choice, with the upright and 12° renders seen beside it.
- **Planes**, back to front: the bow ring (84 % opaque on the light icon, 62 % on dark and tinted), the stem (89 %,
  76 %), the two arms (94 %, 90 %). Each plane has the key's vertical gradient, a 5 px lit rim, and casts a soft
  shadow on what lies behind it (cut out under the plane itself, so its tint stays clean). Where a plane overlaps
  the one behind, the glass brightens (white at 12 to 16 %). One specular highlight from the upper left covers the
  whole key.
- **Plate.** Under the planes, a lighter glass layer surrounds the whole key (it used to be a halo behind the bow
  only): the key's silhouette widened by 44 px, the bow as a full disc, filled with a 14 to 20 % tint of the key's
  colour and edged by a 4 px lit rim.
- **Fixed lighting.** Every shape is a full-size rect painted through a mask; only the masks carry the tilt. So the
  gradients, the rims' upper-left light, the highlight and the shadows (straight down) keep their direction, and
  no opacity adds up where strokes of one plane meet.

Before/after and small sizes (180, 120, 87, 58 px): `docs/assets/screenshots/logo-116/`. The social preview
(`docs/assets/social-preview.svg`) and the README banner (`docs/assets/banner.svg`) embed the light icon. The PNGs are
rendered from the SVGs with headless Chromium (SVG masks and filters as a browser draws them):
`google-chrome --headless=new --force-device-scale-factor=1 --window-size=1024,1024 --default-background-color=00000000 --screenshot=<out.png> <icon.svg>`
(`1280,640` for the social preview). `AppIcon*.png` are the same renders without the `mask-preview` clip and
without alpha.

README banner, 1280 × 360 at 2x (`docs/assets/banner.png`, 2560 × 720, transparent corners), from the repository root (macOS
path of Chrome; elsewhere, `google-chrome`). The text is in Inter, a Latin subset embedded in the SVG, so no font has to be
installed (licence: `docs/assets/Inter-OFL.txt`, [THIRD-PARTY.md](THIRD-PARTY.md)):

```sh
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --user-data-dir="$(mktemp -d)" \
  --force-device-scale-factor=2 --window-size=1280,360 --hide-scrollbars --default-background-color=00000000 \
  --screenshot="$PWD/docs/assets/banner.png" "file://$PWD/docs/assets/banner.svg"
```

Look at it full size and at 390 px wide (the README on a phone). The vault in it is a drawing with demo names only.

The Liquid Glass layered icon (`.icon`, Icon Composer: real-time
specular, clear look) needs the Icon Composer app: pending (#30), see HIG
[App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons).

## Screens

| Screen | Glass (functional layer) | Content layer | Primary action | Decision | HIG |
|---|---|---|---|---|---|
| My Vaults (`MyVaultsView`, home) | Navigation bar; toolbar: Sort · Open Vault · Generator · Settings, all four visible in one primary group, no "…" overflow (owner feedback F9, #131; #193), symbols at the system size (#222) | `List`: pinned section, other vaults; rows with storage, place, dates, size, state; the unlocked vault's row adds "Unlocked" (symbol and words) and a bordered Lock button on its own line (#253); empty state | "Open Vault", `.glassProminent` in the empty state only (the exception above); with vaults, the toolbar button | Kept standard; swipe and context menus for pin, hide, check, locate, remove; the check state is a symbol + VoiceOver label, colour never alone; the unlocked vault is listed even when hidden, so that it can always be locked (`ui.vault_back`) | [Lists and tables](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables), [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars) |
| Unlock (`UnlockView`) | Navigation bar, toolbar | `Form` with the password field and its eye button; the shown text is a line under the field, which stays a secure field (#318) | "Unlock", `.glassProminent` in the form (the exception above) | Kept standard, one glass action; "Cancel" while opening is a plain button. After a lock, footnote rows say how the save is doing and that an unfinished editor was dropped; a save that failed is an alert (#254) | [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons), [Text fields](https://developer.apple.com/design/human-interface-guidelines/text-fields) |
| Vault outline (`DatabaseOutlineView`) | Navigation bar; toolbar: New Entry · Save (only with unsaved changes; a progress indicator while saving) · Lock; with unsaved changes, a greyed back button in the system one's place (#253) | `List` with expandable groups, under a header with the top group's name and its Edit button (#213); first, with unsaved changes, a "Not Saved" section, "Saving…" during a save, with "Stop Saving" after 2 s | none (browsing screen) | Save is a word, not a symbol: none says "save" alone (ui.save_button, #254); a failed save is an alert. Restore, Move and Delete are in each row's menu and swipe, and visible on an entry's screen, never in a "…" menu (#193, #213). A swipe's buttons are dark grey (their white title at 5.3:1), Delete a dark red (`DestructiveColor`; the system's red is under 4.5:1 with small text) at the outer edge. On an entry's screen Delete Entry is the last row, as in Apple Contacts: a fourth toolbar button would not fit a narrow window. The bin's menu and swipe hold Empty Recycle Bin. What goes to the bin goes at once and is said; what goes for good is asked in an alert, which scrolls at the largest text sizes (#299). Kept standard, back included, while everything is saved. With unsaved changes the system button is hidden, which also turns its swipes off, and a toolbar button with the same symbol takes its place: a disabled system button cannot answer a tap, and this one must say why (`ui.vault_back`). Grey is not the only sign: the "Not Saved" section is on top of the list, a tap or the edge swipe shows the alert, and VoiceOver reads "Back, unavailable: changes not saved". A search field (`.searchable`, placed by the system for the window) shows, in place of the groups, the entries it finds, each with the names of its groups; the rows have the same menu and swipe as in the list, and "Not Saved" stays on top ([LOT-024](lots/LOT-024-browse-search.md) part 1). The adaptive root comes with part 2 | [Lists and tables](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables), [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars) |
| Group picker (`GroupPickerView`, sheet from Move, #213) | Navigation bar (Cancel) | `List`: every group, indented by depth up to six levels; a group that cannot be chosen keeps its row, with the reason and no button | none (a tap on a group moves) | One tap, as Mail's own move; the reason is secondary text, not a dimmed button, so that it can be read; VoiceOver hears the group above, since names repeat | [Lists and tables](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables), [Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets) |
| Entry (`EntryDetailView`), one-time code row (#34) | Navigation bar; toolbar: Edit | A row like the other filled fields: digits in two groups, seconds left as a number and a ring in the label colour, copy button; without a code, a sentence says why | none (a tap copies) | The number carries the time, the ring only repeats it: no colour has a meaning (no red at the end) and nothing is animated. The ring is not the brand yellow (never a glyph on a light background, brand.colors) | [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility), [Motion](https://developer.apple.com/design/human-interface-guidelines/motion) |
| Generator (`GeneratorView`, sheet from My Vaults' toolbar; later from the entry editor, #39) | Navigation bar (close: a cross), Regenerate and Copy as bordered buttons on one row (content layer); "Use Password" pinned at the bottom from the editor | `Form`: type (password / passphrase) first; value, strength (words + bits + bar), Regenerate · Copy; presets (#136), one bordered button per official text, ANSSI first, then the Recommendations link; length or words; groups or separator, capitals, digit | Standalone: none prominent (Copy, a bordered button: local-only pasteboard entry that expires); from the editor: "Use Password", `.glassProminent` | The value is masked while the app is not active (app switcher snapshot); it sits at the top of a fixed area, the room of its mode's longest output (128 characters, or 20 words with the chosen separator and digit), so nothing below moves when the length, the word count or the value changes (generator.value_height, #219; a password is drawn with word joiners and a passphrase breaks only at a space or hyphen separator, so each wraps like its template; at standard text sizes the area is always that whole room, never scrolled inside; at accessibility sizes it is that room capped at half the form's visible height, measured on the form, and the value scrolls inside it, option B, #229); the last character group cannot be switched off (footer says why); strength in words, colour never alone; the level also named next to the length, nothing drawn along the slider (#220); slider and switches in the controls' tint (#221, #230); a preset button names its source and what it sets in the current mode, a radio dot (and VoiceOver's "selected") on the last one tapped, while the options of the mode on screen equal it: a new opening marks nothing, even when the remembered options come from a tap, as many columns as fit, one at accessibility sizes; Passphrase mode offers only the sources whose quotes give a word count | [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons), [Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets) |
| Recommendations (`RecommendationsView`, pushed from the generator, #136) | Navigation bar (back) | `Form`: how the presets are made that no source reviewed or endorsed Kadbix, and that the strength levels are Kadbix's own, starting at bit figures of ANSSI's guide, so a preset can read Weak even if its source recommends it; then per preset: its full name, what it takes from the text and what is Kadbix's choice, the quotes word for word in their own language with their section, the document's title as the link, its dates and licence, and « Secondary source » for WPA2 (generator.preset_wpa2) | none (reading screen) | Everything but the link reads offline; quotes and values come from `GeneratorPreset` (KDBXKit), checked against `docs/research/PASSWORD-RECOMMENDATIONS.md`; links underlined, in the controls' tint, never the brand yellow on a white row | [Lists and tables](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables) |
| Settings (`SettingsView`, sheet from My Vaults' toolbar, #198) | Navigation bar (close: a cross) | `Form`: "Reveal Hidden Values" (#167), an inline picker whose two choices are rows with a check mark, titled by the section header, with a footer on when a shown value hides; What's New and Language (#302, #303), pages of the same sheet; Contact (#304): "Write to the Developer" and the address, selectable; About: the version and build, selectable, "Development build · <commit>" in Debug (#200), the word-list credit | none (the choice is stored on change) | Inline rather than menu style: the menu value truncated at AX5 on an iPhone SE (Mac check of #199); the check mark, the only sign of the chosen mode, takes the controls' tint (`kadbixControlTint()`), never the brand yellow on a white row | [Pickers](https://developer.apple.com/design/human-interface-guidelines/pickers), [Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets) |
| What's New (`WhatsNewView`, #302): a sheet over My Vaults once per version, and a page of Settings | Navigation bar | `List`: one row per note, symbol, title, one or two sentences; the notes are in `ReleaseNotes.swift` | "Continue", `.glassProminent` at the bottom of the sheet; none in Settings | A sheet, not a full-screen cover: a swipe closes it too, so nothing stands long between the user and a vault. Opened by My Vaults only (`LaunchWindows`), never over an unlock screen or an open vault, nor while one stays unlocked behind it: the sheet would cover the Lock of its row (`ui.vault_back`); after any message about a save (#286) | [Onboarding](https://developer.apple.com/design/human-interface-guidelines/onboarding), [Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets) |
| Languages (`LanguagesView`, #303): a sheet after What's New at the first launch only, and a page of Settings | Navigation bar | `List`: each language in its own name, a check mark on the one in use; footer: where the language is set | "Continue" in the sheet; none in Settings | A tap opens an alert: how to switch, who translated it, GitHub, e-mail. The switch itself is made in the system's Settings, and the alert gives the whole way there, as Settings may open on its first page (Apple, [WWDC19 session 403](https://developer.apple.com/videos/play/wwdc2019/403/): "Launching to Settings is the best way to allow your users to switch the language of your app"). `UIPrefersShowingLanguageSettings` (`App/Config/Info.plist`) keeps the Language row there with one preferred language | [Alerts](https://developer.apple.com/design/human-interface-guidelines/alerts) |
| AutoFill (placeholder) | — | — | — | No UI yet (LOT-030); left out of the app until then | — |

iPhone Duo (ADR 0006): today's screens are single-column; the simulator renders them unchanged. Folded/unfolded
screenshots and the fold handoff come with the adaptive root (LOT-024), where the layout depends on them. Seen on the
iPhone Duo simulator (unfolded size): the outline list leaves a wider margin on the right than on the left
(`docs/assets/screenshots/lot-021/duo-opened-light.png`, rendered in the app window, not a device): to check in LOT-024.

## Password strength

Thresholds from ANSSI (owner decision 2026-12-09, #135; `generator.strength_reference` in docs/DECISIONS.md): the
« taille de clé équivalente en bits » of the guide [ANSSI-PG-078](https://messervices.cyber.gouv.fr/documents-guides/anssi-guide-authentification_multifacteur_et_mots_de_passe.pdf) v2.0, table 3 p. 28, quoted in
[PASSWORD-RECOMMENDATIONS.md](research/PASSWORD-RECOMMENDATIONS.md). Applied to the exact entropy the generator computes
from its options (`PasswordStrength` in KDBXKit, vectors in `Fixtures/vectors/generator.json`):

| Label (EN / FR) | Entropy | ANSSI table 3 |
|---|---|---|
| Weak / Faible | under 65 bits | below « Faible à moyen » |
| Fair / Moyen | 65 to under 85 bits | « Faible à moyen », ≈ 65 |
| Strong / Fort | 85 to under 100 bits | « Moyen à fort », ≈ 85 |
| Very Strong / Très fort | 100 bits and more | « Fort à très fort », ≥ 100 |

The length row names the current level next to the length, « 20 caractères · Très fort » (`GeneratorModel.lengthSummary`,
the level from `RandomPasswordOptions.strength(atLength:)`, the meter's words), so that it stays in view while the slider
moves, even when the meter has scrolled away at large text sizes; it is the Stepper's own label, so it wraps rather
than squeezing the buttons, in the room of the longest level's text at 128 characters drawn hidden behind it, so that
crossing a level never changes its line count (docs/DECISIONS.md generator.length_level, #220, owner decision « Niveau courant seul »). The
slider draws nothing along its track (the small unlabelled marks of #135 are gone: too small and meaningless without a
legend; segments with level names did not fit, the short levels taking 2 to 6 % of the track) and keeps the controls'
tint, never a strength colour (#221): dark grey in light mode, yellow in dark mode (#230). It is a plain slider over whole lengths so that every length stays reachable
(`LengthSlider`: native ticks snap the thumb onto or near them on iOS 26). VoiceOver moves the slider one length per
swipe and reads the length with its level (« 24 caractères, Très fort »), as it reads the Stepper. The footer gives the
very strong length (`RandomPasswordOptions.shortestLength(for:)`) with the
ANSSI credit, with no flag (docs/DECISIONS.md generator.no_flag, #136). Past 100 bits the gain is marginal: the owner's feedback (F13, #135), not an ANSSI statement; the bar
still grows to 128 bits.

The default passphrase has 8 EFF words (8·log2(7776) ≈ 103.4 bits, Very Strong; owner decision 2026-12-24, #170;
docs/DECISIONS.md generator.default_words). It had 6 words (≈ 77.5 bits), which these thresholds read Fair; 7 words
(≈ 90.5 bits) read Strong, 3 words (≈ 38.8 bits) Weak. Word counts already remembered do not change: every option is
stored as soon as one changes, so whoever changed any option before #170 keeps 6 words. A stored count outside 3…20 is
read as the default. The default password (21 characters, the four groups, ≈ 137.5 bits) is Very Strong too.

The label is always written next to the bar: colour never carries it alone.
