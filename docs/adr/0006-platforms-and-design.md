# 0006 — Platforms, deployment target and design language

**Status:** Accepted — 2026-12-01 (owner). Sources: [docs/research/PLATFORM.md](../research/PLATFORM.md).

## Context
iOS 27 shipped in 2026 and iPhone Duo (foldable, iOS 27.1) went on sale on 23 October 2026. Apple's last figure
(June 2026) put iOS 26 on 79 % of iPhones; a third-party panel (1 December 2026) shows iOS 27 ≈ 61 %, iOS 26 ≈ 32 %.
Liquid Glass and its SwiftUI APIs (`glassEffect`, `GlassEffectContainer`, `.buttonStyle(.glass)`,
`.glassProminent`) are iOS 26+. Apple's HIG has a page "Designing for iPhone Duo".

## Decision
- **Deployment target iOS/iPadOS 26.0**; iPhone Duo-specific APIs behind `#available(iOS 27.1, *)`.
- **SwiftUI** only, native glass APIs; glass for the floating functional layer (bars, floating controls), never on
  content; one `.glassProminent` primary action per screen; no custom bar backgrounds.
- **Layouts by size class and scene size**, never by `userInterfaceIdiom`, device model or `UIScreen`: one root
  that switches `TabView` (compact) ↔ `NavigationSplitView` (regular), selection by stable IDs, open item handed
  over across fold/unfold and window resizes.
- Build with the latest Xcode for releases (needed for Duo layout); the CI builds with Xcode 26.x (runner
  labels in [CI.md](../CI.md#runners-and-minutes)), switched to the Xcode 27 runner label when the first iOS 27 SDK API
  lands (`MACOS_RUNNER` and `MACOS_APP_RUNNER` variables).

## Alternatives rejected
| Option | Why not |
|---|---|
| iOS 27 minimum (as SwiftHFR) | Drops about a third of active devices today for no engine benefit |
| iOS 17/18 minimum | No Liquid Glass APIs; two design systems to maintain |
| UIKit | Slower to build adaptive layouts; SwiftUI covers every screen we need |

## Consequences
- Each screen has a Liquid Glass decision row (converted/kept, reason, HIG link) in `docs/DESIGN.md` (LOT-021).
- Screenshots for every UI PR: iPhone, iPad, iPhone Duo folded and unfolded, light/dark, largest Dynamic Type.
