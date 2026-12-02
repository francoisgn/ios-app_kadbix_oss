# 0008 — A native macOS app, planned from the start, shipped after iOS 1.0

**Status:** Accepted — 2026-12-02 (owner)

## Context
Users of KeePass clients expect a Mac app too (KeeForge and Strongbox ship one). `KDBXKit` already builds for macOS
(`Package.swift` declares `.macOS(.v26)`, the macOS CI job tests it). SwiftUI and AuthenticationServices (credential
provider extensions) exist on macOS. Building both apps now would split the effort before iOS 1.0.

## Decision
- A **native SwiftUI macOS app** (not Mac Catalyst) is milestone **M7**, after iOS 1.0 (M6).
- From LOT-020 on, the code is written so M7 is cheap: shared SwiftUI views and the storage layer use no iOS-only API
  without an `#if os(iOS)` boundary; iOS-only behaviour (haptics, pasteboard expiry API, size-class switching) sits
  behind small adapters; the Xcode project keeps one multiplatform app target ready to gain a macOS destination.
- The macOS app gets its own AutoFill extension, menu bar commands, keyboard shortcuts, multiple windows and
  Mac App Store distribution under the same developer account.

## Alternatives rejected
| Option | Why not |
|---|---|
| macOS in parallel with iOS now | Splits review and Mac-session time before the first TestFlight |
| Mac Catalyst | An iPad app on the Mac; weaker than native SwiftUI for menus, windows and keyboard |
| No Mac app | Users keep a second client on the Mac; a free native one is a differentiator |

## Consequences
- Every UI review asks "does this compile for macOS?" once the destination exists (LOT-070); until then, the rule
  above is checked in review.
