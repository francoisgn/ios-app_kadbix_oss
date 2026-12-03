// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
#if canImport(UIKit)
import UIKit
#endif
@testable import Kadbix

/// The design system's rules (docs/DESIGN.md, ADR 0006): one source for the app's symbols, which all exist on the
/// platform; one prominent action per screen, only through the design system; the app ships its icon.
@Suite("Design system")
struct DesignSystemTests {
    /// The SwiftUI sources of the app's screens, read in place (simulator tests run on the host, like the fixtures).
    static let views = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Kadbix/Views")

    static func viewSources() throws -> [(name: String, text: String)] {
        let files = try FileManager.default.contentsOfDirectory(at: views, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        return try files.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    @Test("Every symbol of the app exists on this platform", arguments: KadbixSymbol.allCases)
    func symbolResolves(symbol: KadbixSymbol) {
        #if canImport(UIKit)
        #expect(UIImage(systemName: symbol.name) != nil, "\(symbol.name)")
        #endif
    }

    @Test("Screens name symbols through KadbixSymbol, never as string literals")
    func noLiteralSymbols() throws {
        let sources = try Self.viewSources()
        #expect(!sources.isEmpty)
        for (name, text) in sources {
            #expect(!text.contains("systemImage: \""), "\(name)")
            #expect(!text.contains("systemName: \""), "\(name)")
        }
    }

    @Test("At most one prominent action per screen, and only through kadbixPrimaryAction()")
    func onePrimaryAction() throws {
        for (name, text) in try Self.viewSources() {
            #expect(!text.contains(".glassProminent"), "\(name)")
            #expect(text.components(separatedBy: ".kadbixPrimaryAction()").count - 1 <= 1, "\(name)")
        }
    }

    @Test("The app bundle carries its icon (AppIcon compiled by the asset catalog)")
    func appIcon() throws {
        let icons = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
        let primary = try #require(icons["CFBundlePrimaryIcon"] as? [String: Any])
        #expect(primary["CFBundleIconName"] as? String == "AppIcon")
    }
}
