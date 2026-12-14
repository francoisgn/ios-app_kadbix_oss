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

    @Test("The logo of the app-switcher cover and the empty My Vaults screen ships in the app (#111, #116)")
    func logoAsset() {
        #if canImport(UIKit)
        #expect(UIImage(named: KadbixLogo.asset) != nil)
        #elseif canImport(AppKit)
        #expect(NSImage(named: KadbixLogo.asset) != nil)
        #endif
    }

    @Test("The app-switcher cover and the empty My Vaults screen show the app's logo, not a symbol (#111, #116)")
    func logoScreens() throws {
        for screen in ["Kadbix/Views/PrivacyCoverView.swift", "Kadbix/Views/MyVaultsView.swift"] {
            let text = try String(contentsOf: Self.app.appending(path: screen), encoding: .utf8)
            #expect(try Self.count(#"KadbixLogo\("#, in: text) == 1, "\(screen)")
        }
    }

    @MainActor
    @Test("My Vaults keeps its toolbar buttons visible: no secondary placement, so no \"…\" overflow (#131)")
    func myVaultsToolbarVisible() throws {
        let text = try String(contentsOf: Self.app.appending(path: "Kadbix/Views/MyVaultsView.swift"), encoding: .utf8)
        #expect(try Self.count(#"\.secondaryAction"#, in: text) == 0)
        // One group in the primary placement holds the three, each a ToolbarIcon drawn larger (owner F9: "plus gros").
        // The font is what the bar honours; `.imageScale` had no visible effect (Fable review of #141, measured).
        #expect(try Self.count(#"ToolbarItemGroup\(placement: \.primaryAction\)"#, in: text) == 1)
        #expect(try Self.count(#"ToolbarIcon\(title: "[^"]+", symbol: \.(sort|openVault|generator)\)"#, in: text) == 3)
        // The body applies it: without `.font(Self.font)` the glyphs fall back to the bar's size (review round 2).
        #expect(try Self.count(#"\.font\(Self\.font\)"#, in: text) == 1)
        #expect(ToolbarIcon.font == .title2)
    }

    @Test("My Vaults opens Settings from a gear on the leading edge, read \"Settings\" by VoiceOver (#198)")
    func myVaultsSettingsButton() throws {
        let text = try String(contentsOf: Self.app.appending(path: "Kadbix/Views/MyVaultsView.swift"), encoding: .utf8)
        #expect(try Self.count(#"ToolbarItem\(placement: \.navigation\)"#, in: text) == 1)
        #expect(try Self.count(#"ToolbarIcon\(title: "Settings", symbol: \.settings\)"#, in: text) == 1)
        #expect(try Self.count(#"SettingsView\(version: \.current\)"#, in: text) == 1)
        #expect(KadbixSymbol.settings.name == "gearshape")
    }

    @Test("Settings › About: the version is selectable, Debug builds are marked with their commit, the word list is credited (#198, #200)")
    func settingsAbout() throws {
        let text = try String(contentsOf: Self.app.appending(path: "Kadbix/Views/SettingsView.swift"), encoding: .utf8)
        #expect(try Self.count(#"Text\(version\.summary\)\s*\.textSelection\(\.enabled\)"#, in: text) == 1)
        // The development mark, with the commit (#200), selectable too.
        let development = #"if version\.isDevelopmentBuild \{\s*(?://[^\n]*\s*)*Text\(version\.developmentLabel\)"#
            + #"\s*\.foregroundStyle\(\.secondary\)\s*\.textSelection\(\.enabled\)"#
        #expect(try Self.count(development, in: text) == 1)
        #expect(try Self.count(#"Text\("Words from the EFF large word list \(eff\.org, CC BY 4\.0\)\."\)"#, in: text) == 1)
    }

    @Test("My Vaults: modified, opened and size are the smallest text of a row (#144), every line of them uses it")
    @MainActor func vaultMetadataSmall() throws {
        #expect(VaultRow.metadataFont == .caption2)
        let text = try String(contentsOf: Self.app.appending(path: "Kadbix/Views/MyVaultsView.swift"), encoding: .utf8)
        // Each line pinned on its own: the modified/size group (the `ViewThatFits`) and the opened line.
        let group = #"ViewThatFits\(in: \.horizontal\) \{(?:\n[^\n]*){1,6}?\n\s*\}\n\s*\.font\(Self\.metadataFont\)"#
        #expect(try Self.count(group, in: text) == 1, "the modified/size group")
        #expect(try Self.count(#"Text\("Opened [^\n]*\n\s*\.font\(Self\.metadataFont\)"#, in: text) == 1, "the opened line")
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

    @Test("No tap target that only responds where it draws: no plain or borderless button style, no onTapGesture (#109)")
    func noPartialTapTargets() throws {
        // A plain or borderless button, or a tap gesture, responds only on what its content draws: in a list the empty
        // space and the margins of a row stay dead (#109). Rows use the default style, which the List makes whole.
        let partial = #"buttonStyle\(\s*\.(plain|borderless)|PlainButtonStyle\(|BorderlessButtonStyle\(|\.onTapGesture"#
        for (name, text) in try Self.sources() {
            let code = text.replacing(try Regex(#"/\*[\s\S]*?\*/"#), with: "").replacing(try Regex(#"//[^\n]*"#), with: "")
            #expect(try Self.count(partial, in: code) == 0, "\(name)")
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
