// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// The six languages (docs/DECISIONS.md l10n.languages): every string of the catalog has its translation in each, and
/// the built app resolves them.
@Suite("Localisation")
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

    /// All but English, whose texts are the keys. `docs/l10n/README.md`: `scripts/translations.py apply` writes the last four.
    static let translations = ["fr", "es", "zh-Hans", "hi", "ar"]

    @Test("Every string of the catalog is translated", arguments: translations)
    func everyStringIsTranslated(language: String) throws {
        let catalog = try Self.load()
        #expect(catalog.sourceLanguage == "en")
        #expect(!catalog.strings.isEmpty)
        for (key, entry) in catalog.strings {
            let unit = entry.localizations?[language]?.stringUnit
            #expect(unit?.state == "translated", "\(key)")
            #expect(unit?.value.isEmpty == false, "\(key)")
        }
    }

    @Test("The built app resolves the catalog in each language", arguments: translations)
    func bundle(language: String) throws {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"), "\(language).lproj in the app")
        let bundle = try #require(Bundle(path: path))
        let catalog = try Self.load()
        for (key, entry) in catalog.strings {
            let expected = try #require(entry.localizations?[language]?.stringUnit?.value)
            #expect(bundle.localizedString(forKey: key, value: "MISSING", table: nil) == expected, "\(key)")
        }
        let home = ["fr": "Mes coffres", "es": "Mis bóvedas", "zh-Hans": "我的密码库", "hi": "मेरे वॉल्ट", "ar": "خزناتي"]
        #expect(bundle.localizedString(forKey: "My Vaults", value: nil, table: nil) == home[language])
    }

    @Test("The name proposed for the group of an import is stored in the vault: no invisible character in it", arguments: translations)
    func storedName(language: String) throws {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
        let name = try #require(Bundle(path: path)).localizedString(forKey: "Import %@ %@", value: "MISSING", table: nil)
        #expect(name != "MISSING" && !name.unicodeScalars.contains { $0.properties.generalCategory == .format })
    }

    /// Literal UI strings of the app's screens, read from the sources: the first string argument of the SwiftUI calls
    /// that take a `LocalizedStringKey`, and the message switches (`case .x: "…"`); an interpolation becomes `%@`.
    static func sourceStrings() throws -> Set<String> {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Kadbix/Views")
        let calls = #"(?:Text|Button|Label|LabeledContent|Section|Toggle|Menu|Picker|ContentUnavailableView|navigationTitle)"#
            + #"\(\s*"((?:[^"\\]|\\\((?:[^()"]|\([^()]*\))*\))*)""#
        let cases = #"case \.\w+(?:\([^)]*\))?: "([^"\\]*)""#
        // SecureField and String(localized:) take keys too; a ternary between two literals gives two keys.
        let others = #"(?:SecureField\(|String\(localized:)\s*"([^"\\]*)""#
        let ternaries = #"\?\s*"([^"\\]*)"\s*:\s*"([^"\\]*)""#
        var strings = Set<String>()
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for pattern in [calls, cases, others, ternaries] {
                for match in text.matches(of: try Regex(pattern)) {
                    for index in 1..<match.output.count {
                        guard let literal = match.output[index].substring else { continue }
                        let key = String(literal).replacing(try Regex(#"\\\((?:[^()]|\([^()]*\))*\)"#), with: "%@")
                        strings.insert(key)
                    }
                }
            }
        }
        return strings
    }

    @Test("Every literal UI string of the screens is in the catalog (none escapes translation)")
    func sourcesCovered() throws {
        let strings = try Self.sourceStrings()
        #expect(strings.count > 20, "the scan finds the screens' strings")
        for expected in ["My Vaults", "Modified %@", "Password", "Untitled", "Vaults", "Other Vaults"] {
            #expect(strings.contains(expected), "the scan sees \(expected)")
        }
        let keys = Set(try Self.load().strings.keys)
        for string in strings.sorted() {
            #expect(keys.contains(string), "\(string)")
        }
    }
}
