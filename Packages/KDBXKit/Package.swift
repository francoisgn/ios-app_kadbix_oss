// swift-tools-version: 6.2
// KDBXKit: clean-room reader/writer of KeePass KDBX databases (docs/specs/README.md).
// Apple platforms: Apple frameworks only. Linux (CI only): Apple's swift-crypto, linked for Linux alone (ADR 0003).
// GZip (KDBX compression flag 1) uses the system zlib, shipped by every Apple SDK and by the swift:6.2 Linux image
// (package zlib1g-dev), through the `CZlib` module map: no third-party code.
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
        .systemLibrary(name: "CZlib", providers: [.apt(["zlib1g-dev"])]),
        .target(
            name: "KDBXKit",
            dependencies: [
                "CZlib",
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
                .product(name: "_CryptoExtras", package: "swift-crypto", condition: .when(platforms: [.linux]))
            ],
            // The EFF large word list for passphrases, as published (docs/THIRD-PARTY.md, docs/DECISIONS.md generator.wordlist).
            resources: [.copy("Resources/eff_large_wordlist.txt")]
        ),
        .testTarget(name: "KDBXKitTests", dependencies: ["KDBXKit"], resources: [.copy("Fixtures")])
    ],
    swiftLanguageModes: [.v6]
)
