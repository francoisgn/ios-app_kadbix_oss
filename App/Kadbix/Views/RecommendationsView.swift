// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI

/// The texts behind the generator's presets (#136): each source with its name, what its preset takes from it, the
/// quotes word for word in their own language, and the link to the official document. Readable offline: only the link
/// needs a network.
struct RecommendationsView: View {
    var body: some View {
        Form {
            Section {
                Text("Each preset sets the generator from a published text, quoted here word for word.")
                Text("None of these organizations has reviewed or endorsed Kadbix.")
                Text("The strength levels are Kadbix’s own. They start at 65, 85 and 100 bits, figures taken from ANSSI’s guide.")
                Text("A preset can read Weak even if its source recommends it.")
            }
            ForEach(GeneratorPreset.all) { preset in
                Section {
                    Text(preset.summary)
                    ForEach(preset.quotes, id: \.text) { quote in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(preset.source.quoted(quote.text)).italic()
                            Group {
                                if let section = quote.section {
                                    Text(verbatim: section)
                                } else {
                                    Text("Opening text, before the first heading")
                                }
                            }
                            .font(.footnote).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    source(preset.source)
                } header: {
                    Text(preset.name)
                }
            }
        }
        .navigationTitle("Recommendations")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    @ViewBuilder private func source(_ source: GeneratorPreset.Source) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let link = source.link {
                Link(destination: link) {
                    Label {
                        // At its natural height: at the largest text size the list cut the title's last word.
                        Text(source.inItsLanguage(source.title)).underline().multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        // Named here too: in a list, a label's icon takes the accent colour, not the tint.
                        Image(systemName: KadbixSymbol.openURL.name).foregroundStyle(ControlTint.color)
                    }
                }
                // Never the brand yellow on a white row (docs/DECISIONS.md brand.colors).
                .kadbixControlTint()
            }
            if source.isSecondary {
                Text("Secondary source: this paper quotes IEEE 802.11i; the standard itself has not been read.").font(.footnote)
            }
            if let updated = GeneratorPreset.day(source.updated), let read = GeneratorPreset.day(source.read) {
                Text("Date shown by the source: \(updated); read: \(read)").font(.footnote).foregroundStyle(.secondary)
            }
            if let licence = source.licence {
                Text(verbatim: licence).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

extension GeneratorPreset {
    /// The button's acronym, then whose it is: the same form for every preset.
    var name: LocalizedStringResource {
        switch id {
        case .anssi: "ANSSI (France)"
        case .nist: "NIST (United States)"
        case .cccs: "CCCS (Canada)"
        case .windowsLAPS: "LAPS (Microsoft Windows)"
        case .wpa2: "WPA2 (Wi-Fi)"
        }
    }

    /// What the preset takes from the text, and what is Kadbix's own choice.
    var summary: LocalizedStringResource {
        switch id {
        case .anssi: "For a password nobody has to remember, more than 20 characters: 21. The four groups are Kadbix’s choice."
        case .nist: "At least 15 characters when it is the only factor. NIST asks for no mix: the four groups are Kadbix’s choice."
        case .cccs:
            "The Canadian Centre for Cyber Security recommends at least 12 characters or passphrases of at least 4 words and 15 characters."
        case .windowsLAPS: "Defaults of a Windows administrator password feature: 14 characters or 6 words, here from Kadbix’s word list."
        case .wpa2:
            "20 characters, from a warning about shorter passphrases, not a recommended length. The four groups are Kadbix’s choice."
        }
    }

    /// A date of the engine, a day (2021-10-08) or a month (2005-05), as the user reads dates; nil when it is neither.
    /// In UTC both ways: the day never shifts with the device's time zone.
    static func day(_ iso: String) -> String? {
        let isMonth = iso.count == 7
        guard let date = try? Date(isMonth ? iso + "-01" : iso, strategy: .iso8601.year().month().day()) else { return nil }
        var style = isMonth ? Date.FormatStyle().month(.wide).year() : Date.FormatStyle(date: .long, time: .omitted)
        style.timeZone = .gmt
        return date.formatted(style)
    }
}

extension GeneratorPreset.Source {
    var link: URL? { URL(string: url) }

    /// `text` marked with the source's language, for VoiceOver's pronunciation.
    func inItsLanguage(_ text: String) -> AttributedString {
        var marked = AttributedString(text)
        marked.languageIdentifier = language
        return marked
    }

    /// `text` between the quotation marks of the source's language.
    func quoted(_ text: String) -> AttributedString {
        inItsLanguage(language == "fr" ? "«\u{A0}\(text)\u{A0}»" : "“\(text)”")
    }
}
