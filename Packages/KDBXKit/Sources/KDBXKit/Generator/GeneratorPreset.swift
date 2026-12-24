// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Generator options set from an official text (#136), and that text as quoted in
/// docs/research/PASSWORD-RECOMMENDATIONS.md: no figure without its quote. The strength of a preset is the generator's
/// (`PasswordStrength`), never a second scale.
public struct GeneratorPreset: Sendable, Equatable, Identifiable {
    /// Whose text a preset follows.
    public enum Kind: String, Sendable, CaseIterable {
        case anssi, nist, cccs, windowsLAPS, wpa2
    }

    /// The official document a preset follows.
    public struct Source: Sendable, Equatable {
        /// The document's own title as it shows it, in its own language.
        public let title: String
        /// The official address.
        public let url: String
        /// The date a reader sees on the document, never its hidden metadata: an ISO 8601 day (2021-10-08) or month
        /// (2005-05); then the day it was read.
        public let updated: String
        public let read: String
        /// The licence the document is reused under, when it states one.
        public let licence: String?
        /// The language of the title and the quotes (BCP 47).
        public let language: String
        /// True when the document only quotes the official text, which has not been read (WPA2, #148): the app says so.
        public var isSecondary = false
    }

    /// A sentence of the source, word for word.
    public struct Quote: Sendable, Equatable {
        public let text: String
        /// The heading above it in the source (with the page of a paged document); nil before the first heading.
        public let section: String?
    }

    public let id: Kind
    /// The acronym its button shows, the same in every language.
    public let shortName: String
    /// The password options it sets.
    public let random: RandomPasswordOptions
    /// The passphrase options it sets; nil when the quotes give no word count.
    public let passphrase: PassphraseOptions?
    public let source: Source
    public let quotes: [Quote]

    /// Every preset offered, ANSSI first.
    public static let all = [anssi, nist, cccs, windowsLAPS, wpa2]

    /// Every character group: LAPS's complexity 4, and what the Canadian centre calls more complex. ANSSI gives only a
    /// length for a password not memorised, NIST asks for no mix and WPA2 allows all: there it is Kadbix's choice. At
    /// least one character of each, as always.
    private static func everyGroup(length: Int) -> RandomPasswordOptions {
        var options = RandomPasswordOptions.standard
        options.length = length
        return options
    }

    private static let anssi = GeneratorPreset(
        id: .anssi, shortName: "ANSSI",
        // « supérieure à 20 » for a password nobody has to remember: 21 is the first length above it.
        random: everyGroup(length: 21), passphrase: nil,
        source: Source(
            title: "Recommandations relatives à l'authentification multifacteur et aux mots de passe",
            url: "https://messervices.cyber.gouv.fr/documents-guides/anssi-guide-authentification_multifacteur_et_mots_de_passe.pdf",
            updated: "2021-10-08", read: "2026-12-09", licence: "Licence Ouverte v2.0", language: "fr"),
        quotes: [
            Quote(
                text: "Pour ceux ne devant pas être mémorisés, il est recommandé que la longueur minimale soit très grande "
                    + "(supérieure à 20 caractères par exemple).",
                section: "ANSSI-PG-078 v2.0, §4.2, p. 28"),
            Quote(
                text: "minuscules, majuscules, chiffres et certains caractères spéciaux",
                section: "ANSSI-PG-078 v2.0, §4.2, p. 28")
        ])

    private static let nist = GeneratorPreset(
        id: .nist, shortName: "NIST", random: everyGroup(length: 15), passphrase: nil,
        source: Source(
            title: "NIST Special Publication 800-63B", url: "https://pages.nist.gov/800-63-4/sp800-63b.html",
            updated: "2025-08-26", read: "2026-12-09", licence: nil, language: "en"),
        quotes: [
            Quote(
                text: "Verifiers and CSPs SHALL require passwords that are used as a single-factor authentication mechanism "
                    + "to be a minimum of 15 characters in length.",
                section: "Password Verifiers"),
            Quote(
                text: "Verifiers and CSPs SHALL NOT impose other composition rules (e.g., requiring mixtures of different "
                    + "character types) for passwords.",
                section: "Password Verifiers")
        ])

    private static let cccs = GeneratorPreset(
        id: .cccs, shortName: "CCCS", random: everyGroup(length: 12), passphrase: PassphraseOptions(wordCount: 4),
        source: Source(
            title: "Best practices for passphrases and passwords (ITSAP.30.032)",
            url: "https://www.cyber.gc.ca/en/guidance/best-practices-passphrases-and-passwords-itsap30032",
            updated: "2024-02-19", read: "2026-12-09", licence: nil, language: "en"),
        quotes: [
            Quote(text: "For passwords, we recommend that you use a minimum of 12 characters.", section: nil),
            Quote(
                text: "A password made up of lowercase and uppercase letters, as well as numbers and special characters, is more "
                    + "complex than a password containing only lowercase letters.",
                section: "Create complex passwords"),
            Quote(
                text: "Your passphrase should be at least 4 words and 15 characters in length.", section: "Use passphrases")
        ])

    /// Defaults and a recommended complexity of a Windows setting, not a general recommendation.
    private static let windowsLAPS = GeneratorPreset(
        id: .windowsLAPS, shortName: "LAPS", random: everyGroup(length: 14), passphrase: PassphraseOptions(wordCount: 6),
        source: Source(
            title: "Configure policy settings for Windows LAPS",
            url: "https://learn.microsoft.com/en-us/windows-server/identity/laps/laps-management-policy-settings",
            updated: "2025-07-01", read: "2026-12-09", licence: nil, language: "en"),
        quotes: [
            Quote(text: "If not specified, this setting defaults to 14 characters.", section: "PasswordLength"),
            Quote(
                text: "We recommend that you always configure this setting to 4 (or a higher value if supported).",
                section: "PasswordComplexity"),
            Quote(text: "Large letters + small letters + numbers + special characters", section: "PasswordComplexity"),
            Quote(text: "If not specified, this setting defaults to 6 words.", section: "PassphraseLength")
        ])

    /// 20 comes from the warning on short pass-phrases, not from a length the standard recommends (owner decision,
    /// docs/DECISIONS.md generator.preset_wpa2). The four groups are printable ASCII, all allowed: none is left out.
    private static let wpa2 = GeneratorPreset(
        id: .wpa2, shortName: "WPA2", random: everyGroup(length: 20), passphrase: nil,
        source: Source(
            title: "802.11i Authentication and Key Management (AKM) White Paper",
            url: "https://www.cwnp.com/uploads/802-11i_key_management.pdf",
            updated: "2005-05", read: "2026-12-09", licence: nil, language: "en", isSecondary: true),
        quotes: [
            Quote(
                text: "A key generated from a pass-phrase of less than about 20 characters is unlikely to deter attacks.",
                section: "IEEE 802.11i, CWNP p. 8"),
            Quote(
                text: "A pass-phrase is a sequence of between 8 and 63 ASCII-encoded characters.",
                section: "IEEE 802.11i, CWNP p. 9"),
            Quote(
                text: "Each character in the pass-phrase must have an encoding in the range of 32 to 126 (decimal), inclusive.",
                section: "IEEE 802.11i, CWNP p. 9")
        ])
}
