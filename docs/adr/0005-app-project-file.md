# 0005 — App project file: plain Xcode project, folder-synchronized groups

**Status:** Accepted — 2026-12-01 (owner). Same choice as SwiftHFR (ezzz/HFRnow ADR 0012).

## Decision
`App/Kadbix.xcodeproj` is a checked-in Xcode project whose source folders (app, AutoFill extension, tests) are
**folder-synchronized groups**: adding a Swift file never touches `project.pbxproj`, so parallel lots do not
conflict. `KDBXKit` is a local package reference. One shared scheme. CI builds unsigned
(`CODE_SIGNING_ALLOWED=NO`). Signing: automatic, on the owner's Mac only; no certificate or profile committed.

## Alternatives rejected
XcodeGen/Tuist (a new tool everywhere, two sources of truth); SwiftPM-only app (cannot produce an App Store bundle
with extensions).
