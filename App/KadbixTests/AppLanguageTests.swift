// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// #303: the languages the app offers, and what the popup says about each.
@Suite("App languages")
struct AppLanguageTests {
    @Test("The list is the app's own translations, each under its own name, one in use")
    func list() {
        let all = AppLanguage.all(localizations: ["Base", "zh-Hans", "en", "ar", "fr"], current: "fr")
        #expect(Set(all.map(\.id)) == ["en", "fr", "ar", "zh-Hans"])
        #expect(all.filter(\.isCurrent).map(\.id) == ["fr"])
        let names = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0.name) })
        #expect(names["en"] == "English")
        #expect(names["fr"] == "Français")
        #expect(names["ar"] == "العربية")
        #expect(names["zh-Hans"]?.contains("中文") == true)
    }

    @Test("The built app offers at least English and French")
    func bundle() {
        #expect(Set(AppLanguage.all().map(\.id)).isSuperset(of: ["en", "fr"]))
        #expect(AppLanguage.all().filter(\.isCurrent).count == 1)
    }

    @Test("What is said of each translation is true: French is native, English is not, the others wait for a reader")
    func credit() throws {
        let all = AppLanguage.all(localizations: ["en", "fr", "es"], current: "en")
        func credit(_ id: String) throws -> AppLanguage.Credit { try #require(all.first { $0.id == id }).credit }
        #expect(try credit("fr") == .native)
        #expect(try credit("en") == .fluent)
        #expect(try credit("es") == .unread)
    }

    @Test("Every popup asks for help; only a language not in use says how to switch")
    func message() throws {
        let all = AppLanguage.all(localizations: ["en", "fr", "es"], current: "en")
        for language in all {
            #expect(language.message.contains(AppLanguage.callForHelp), "\(language.id)")
            #expect(language.message.contains(language.credit.text), "\(language.id)")
            #expect(language.message.contains(language.switchSteps) == !language.isCurrent, "\(language.id)")
            #expect(language.switchSteps.contains(language.name), "\(language.id)")
        }
        #expect(Set(all.map(\.credit.text)).count == 3)
    }

    @Test("The app's page in Settings always has its Language row (UIPrefersShowingLanguageSettings)")
    func settingsRow() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "UIPrefersShowingLanguageSettings") as? Bool == true)
    }
}
