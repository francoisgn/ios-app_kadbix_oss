// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// English and French from the start (docs/DECISIONS.md l10n.languages): every string of the catalog has its French
/// translation, and the built app resolves them in French.
@Suite("Localisation (EN + FR)")
struct LocalizationTests {
    static let catalog = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Kadbix/Localizable.xcstrings")

    struct Catalog: Decodable {
        let sourceLanguage: String
        let strings: [String: Entry]
    }

    struct Entry: Decodable {
        let localizations: [String: Localization]?
    }

    struct Localization: Decodable {
        let stringUnit: StringUnit?
    }

    struct StringUnit: Decodable {
        let state: String
        let value: String
    }

    static func load() throws -> Catalog {
        try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: catalog))
    }

    @Test("Every string of the catalog is translated into French")
    func everyStringHasFrench() throws {
        let catalog = try Self.load()
        #expect(catalog.sourceLanguage == "en")
        #expect(!catalog.strings.isEmpty)
        for (key, entry) in catalog.strings {
            let unit = entry.localizations?["fr"]?.stringUnit
            #expect(unit?.state == "translated", "\(key)")
            #expect(unit?.value.isEmpty == false, "\(key)")
        }
    }

    @Test("The built app resolves the catalog in French (home screen title: Mes coffres)")
    func frenchBundle() throws {
        let path = try #require(Bundle.main.path(forResource: "fr", ofType: "lproj"), "fr.lproj in the app")
        let french = try #require(Bundle(path: path))
        let catalog = try Self.load()
        for (key, entry) in catalog.strings {
            let expected = try #require(entry.localizations?["fr"]?.stringUnit?.value)
            #expect(french.localizedString(forKey: key, value: "MISSING", table: nil) == expected, "\(key)")
        }
        #expect(french.localizedString(forKey: "My Vaults", value: nil, table: nil) == "Mes coffres")
    }
}
