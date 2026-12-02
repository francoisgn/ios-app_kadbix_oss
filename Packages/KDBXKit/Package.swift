// swift-tools-version: 6.2
// KDBXKit: clean-room reader/writer of KeePass KDBX databases (docs/specs/README.md). No third-party dependency (ADR 0003).
import PackageDescription

let package = Package(
    name: "KDBXKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "KDBXKit", targets: ["KDBXKit"])
    ],
    targets: [
        .target(name: "KDBXKit"),
        .testTarget(name: "KDBXKitTests", dependencies: ["KDBXKit"], resources: [.copy("Fixtures")])
    ],
    swiftLanguageModes: [.v6]
)
