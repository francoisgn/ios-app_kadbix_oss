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
            }
            ForEach(GeneratorPreset.all) { preset in
                Section {
                    Text(preset.summary)
                    ForEach(preset.quotes, id: \.text) { quote in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(preset.source.quoted(quote.text)).italic()
                            Text(verbatim: quote.section).font(.footnote).foregroundStyle(.secondary)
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
                Text("Source dated \(updated), read \(read)").font(.footnote).foregroundStyle(.secondary)
            }
            if let licence = source.licence {
                Text(verbatim: licence).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

extension GeneratorPreset {
    /// The organisation or product behind the preset, in full.
    var name: LocalizedStringResource {
        switch id {
        case .anssi: "ANSSI 🇫🇷"
        case .nist: "NIST (United States)"
        case .cccs: "Canadian Centre for Cyber Security"
        case .windowsLAPS: "Microsoft Windows LAPS"
        case .wpa2: "Wi-Fi WPA2"
        }
    }

    /// What the preset takes from the text, and what is Kadbix's own choice.
    var summary: LocalizedStringResource {
        switch id {
        case .anssi: "For a password nobody has to remember, more than 20 characters: 21, from every group."
        case .nist: "At least 15 characters when it is the only factor. NIST asks for no mix: the four groups are Kadbix’s choice."
        case .cccs: "At least 12 characters for a password, at least 4 words and 15 characters for a passphrase."
        case .windowsLAPS: "Defaults of a Windows administrator password feature: 14 characters or 6 words, here from Kadbix’s word list."
        case .wpa2: "20 characters, from a warning about shorter passphrases, not a length the standard recommends. It allows 8 to 63."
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
