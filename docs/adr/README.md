# Architecture decision records

One file per decision: context, decision, rejected options, consequences. A decision is changed by a new ADR that
replaces it, never by editing an accepted one.

| ADR | Decision | Status |
|---|---|---|
| [0001](0001-license-mpl-and-trademark.md) | MPL-2.0 for the code, the name and logo protected by a trademark policy | Accepted |
| [0002](0002-clean-room.md) | Clean-room implementation from the official specifications; gaps closed by black-box observation | Accepted |
| [0003](0003-engine-dependencies-and-crypto.md) | No third-party code in the shipped app; Apple crypto on device, swift-crypto on Linux CI only | Accepted |
| [0004](0004-storage-through-files-app.md) | Databases opened through the Files app, no cloud SDK; atomic verified writes and merge | Accepted |
| [0005](0005-app-project-file.md) | Plain Xcode project with folder-synchronized groups | Accepted |
| [0006](0006-platforms-and-design.md) | iOS/iPadOS 26+, SwiftUI with Liquid Glass, size-class layouts | Accepted |
| [0007](0007-dirty-room-protocol.md) | Dirty-room protocol: a separate auditor reads GPL clients, hands over facts only, confirmed black-box | Accepted |
| [0008](0008-macos-app.md) | Native SwiftUI macOS app as milestone M7, code kept multiplatform from LOT-020 | Accepted |
