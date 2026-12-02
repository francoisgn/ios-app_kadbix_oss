// swift-tools-version: 6.2
// KDBXKit: clean-room reader/writer of KeePass KDBX databases (docs/specs/README.md).
// Apple platforms: Apple frameworks only. Linux (CI only): Apple's swift-crypto, linked for Linux alone (ADR 0003).
import PackageDescription

let package = Package(
    name: "KDBXKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "KDBXKit", targets: ["KDBXKit"])
    ],
    dependencies: [
        // Exact pin: a crypto dependency moves only through a reviewed change (ADR 0003).
        .package(url: "https://github.com/apple/swift-crypto.git", exact: "5.2.0")
    ],
    targets: [
        .target(
            name: "KDBXKit",
            dependencies: [
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
                .product(name: "_CryptoExtras", package: "swift-crypto", condition: .when(platforms: [.linux]))
            ]
        ),
        .testTarget(name: "KDBXKitTests", dependencies: ["KDBXKit"], resources: [.copy("Fixtures")])
    ],
    swiftLanguageModes: [.v6]
)
