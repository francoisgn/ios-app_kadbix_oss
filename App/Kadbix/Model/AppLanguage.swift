// SPDX-License-Identifier: MPL-2.0
import Foundation

/// A language the app is translated into (#303). The list is read from the app, so a new translation shows by itself.
///
/// The app never sets its own language. Apple, WWDC19 session 403 (https://developer.apple.com/videos/play/wwdc2019/403/):
/// "do not attempt to set the application language manually in code"; "Launching to Settings is the best way to allow
/// your users to switch the language of your app"; "your app will be relaunched in the target language".
struct AppLanguage: Identifiable, Equatable, Sendable {
    /// Who stands behind a translation.
    enum Credit: Sendable {
        /// The developer's own language.
        case native
        /// The developer speaks it well, not as a native.
        case fluent
        /// Not read by a native speaker yet.
        case unread

        var text: String {
            switch self {
            case .native: String(localized: "This is the developer’s native language.")
            case .fluent: String(localized: "The developer is not a native speaker of this language.")
            case .unread:
                Self.fluent.text + "\n" + String(localized: "No native speaker has checked this translation yet.")
            }
        }
    }

    /// The language's identifier, as its `.lproj` folder names it.
    let id: String
    let isCurrent: Bool

    /// The language in its own words: "English", « Français ».
    var name: String {
        let locale = Locale(identifier: id)
        guard let name = locale.localizedString(forIdentifier: id), let first = name.first else { return id }
        return String(first).uppercased(with: locale) + name.dropFirst()
    }

    /// `docs/DECISIONS.md` `l10n.languages`. A translation leaves `unread` once a native speaker has read it.
    var credit: Credit {
        switch id {
        case "fr": .native
        case "en": .fluent
        default: .unread
        }
    }

    /// What the popup says when the language is chosen.
    var message: String {
        ((isCurrent ? [] : [switchSteps]) + [credit.text, Self.callForHelp]).joined(separator: "\n\n")
    }

    /// The whole way: the system may open Settings on its first page rather than on the app's (seen on the simulators of
    /// iOS 26.5 and 27.3; Apple documents "display your app's custom settings, if it has any").
    var switchSteps: String {
        String(localized: """
            In Settings, go to Apps › Kadbix › Language and choose \(name). \
            Kadbix then closes: open it again to use it in that language.
            """)
    }

    static var callForHelp: String {
        String(localized: "If something reads wrong, or if you would like to add a language, your help is welcome, on GitHub or by email.")
    }

    static func all(
        localizations: [String] = Bundle.main.localizations, current: String? = Bundle.main.preferredLocalizations.first
    ) -> [AppLanguage] {
        localizations.filter { $0 != "Base" }
            .map { AppLanguage(id: $0, isCurrent: $0 == current) }
            .sorted { $0.name < $1.name }
    }
}
