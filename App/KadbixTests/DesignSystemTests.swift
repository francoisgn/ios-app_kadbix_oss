// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
@testable import Kadbix

/// The design system's rules (docs/DESIGN.md, ADR 0006): one source for the app's symbols, which all exist on the
/// platform; one prominent action per screen, only through the design system; the app ships its icon in its three
/// appearances.
@Suite("Design system")
struct DesignSystemTests {
    /// `App/`, read in place (simulator tests run on the host, like the fixtures).
    static let app = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    /// Every Swift file of every target folder under `App/` (the app, its extensions, any added later), at any depth,
    /// except the tests, the project, the shared settings and the design system itself.
    static func sources() throws -> [(name: String, text: String)] {
        let skipped: Set<String> = ["KadbixTests", "Config"]
        let roots = try FileManager.default.contentsOfDirectory(at: app, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .filter { !skipped.contains($0.lastPathComponent) && $0.pathExtension != "xcodeproj" }
        var files: [URL] = []
        for root in roots {
            let walker = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            for case let url as URL in walker where url.pathExtension == "swift"
                && !url.pathComponents.contains("DesignSystem") {
                files.append(url)
            }
        }
        return try files.map { ($0.path(percentEncoded: false), try String(contentsOf: $0, encoding: .utf8)) }
    }

    static func count(_ pattern: String, in text: String) throws -> Int {
        text.matches(of: try Regex(pattern)).count
    }

    @Test("Every symbol of the app exists on this platform", arguments: KadbixSymbol.allCases)
    func symbolResolves(symbol: KadbixSymbol) {
        #if canImport(UIKit)
        #expect(UIImage(systemName: symbol.name) != nil, "\(symbol.name)")
        #elseif canImport(AppKit)
        #expect(NSImage(systemSymbolName: symbol.name, accessibilityDescription: nil) != nil, "\(symbol.name)")
        #endif
    }

    @Test("The scan sees the app's screens, its entry point and the AutoFill extension")
    func scanCoverage() throws {
        let names = try Self.sources().map(\.name)
        for expected in ["Views/RootView.swift", "Views/UnlockView.swift", "KadbixApp.swift",
                         "AutoFill/CredentialProviderViewController.swift"] {
            #expect(names.contains { $0.hasSuffix(expected) }, "\(expected)")
        }
    }

    @Test("A plain-style button responds on its whole area: each `.buttonStyle(.plain)` comes with a `contentShape` (#109)")
    func plainButtonsHaveContentShape() throws {
        // A plain button only responds where its label draws something (the row's empty space was dead, #109).
        for (name, text) in try Self.sources() {
            let plain = try Self.count(#"\.buttonStyle\(\.plain\)"#, in: text)
            #expect(try Self.count(#"\.contentShape\("#, in: text) >= plain, "\(name)")
        }
    }

    @Test("Every symbol argument (systemImage:, systemName:, systemSymbolName:) is a KadbixSymbol, nothing else")
    func noLiteralSymbols() throws {
        // Positive rule: a literal, a raw string, a comment before it or a local constant all fail it.
        for (name, text) in try Self.sources() {
            #expect(try Self.count(#"system(Image|Name|SymbolName)\s*:(?!\s*KadbixSymbol\.)"#, in: text) == 0, "\(name)")
        }
    }

    @Test("No prominent style outside the design system; at most one kadbixPrimaryAction() per file")
    func onePrimaryAction() throws {
        for (name, text) in try Self.sources() {
            #expect(try Self.count(#"[Pp]rominent"#, in: text) == 0, "\(name)")
            #expect(try Self.count(#"kadbixPrimaryAction\s*\("#, in: text) <= 1, "\(name)")
        }
    }

    @Test("The primary action keeps a black label on the yellow tint (brand.colors)")
    func primaryActionLabel() throws {
        let source = try String(contentsOf: Self.app.appending(path: "Kadbix/DesignSystem/PrimaryAction.swift"), encoding: .utf8)
        #expect(source.contains(".foregroundStyle(.black)"))
    }

    @Test("The app bundle carries AppIcon")
    func appIcon() throws {
        let icons = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
        let primary = try #require(icons["CFBundlePrimaryIcon"] as? [String: Any])
        #expect(primary["CFBundleIconName"] as? String == "AppIcon")
    }

    @Test("AppIcon has its three appearances (any, dark, tinted), each with its image")
    func appIconAppearances() throws {
        let folder = Self.app.appending(path: "Kadbix/Assets.xcassets/AppIcon.appiconset")
        let catalog = try JSONDecoder().decode(AssetCatalog.self, from: Data(contentsOf: folder.appending(path: "Contents.json")))
        let kinds = catalog.images.map { image in
            image.appearances?.first { $0.appearance == "luminosity" }?.value ?? "any"
        }
        #expect(kinds.sorted() == ["any", "dark", "tinted"])
        #expect(Set(catalog.images.compactMap(\.filename)).count == 3, "one image per appearance")
        for image in catalog.images {
            let file = try #require(image.filename)
            #expect(FileManager.default.fileExists(atPath: folder.appending(path: file).path(percentEncoded: false)), "\(file)")
        }
    }
}

/// `Contents.json` of an asset-catalog image set, the fields the icon test reads.
private struct AssetCatalog: Decodable {
    let images: [AssetCatalogImage]
}

private struct AssetCatalogImage: Decodable {
    let filename: String?
    let appearances: [AssetCatalogAppearance]?
}

private struct AssetCatalogAppearance: Decodable {
    let appearance: String
    let value: String
}
