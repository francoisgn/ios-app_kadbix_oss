// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// How long a copied secret stays on the clipboard (#103; docs/DECISIONS.md `security.clipboard_lifetime`): 30 s,
/// 1 min (default), 2 min or 5 min, never "Never"; a missing or unknown stored value reads as 1 min.
@MainActor
@Suite("Clipboard lifetime")
struct ClipboardLifetimeTests {
    @Test("The choices are 30 s, 1 min, 2 min and 5 min; none is endless")
    func choices() {
        #expect(ClipboardLifetime.allCases.map(\.seconds) == [30, 60, 120, 300])
        #expect(ClipboardLifetime.standard.seconds == 60)
    }

    @Test("Nothing stored: 1 minute")
    func missing() throws {
        let defaults = try GeneratorModelTests.defaults()
        #expect(ClipboardLifetime.stored(in: defaults) == .standard)
    }

    @Test("A stored choice is read back", arguments: ClipboardLifetime.allCases)
    func roundTrip(choice: ClipboardLifetime) throws {
        let defaults = try GeneratorModelTests.defaults()
        choice.store(in: defaults)
        #expect(ClipboardLifetime.stored(in: defaults) == choice)
    }

    @Test("An unknown or damaged stored value falls back to 1 minute (tolerant read)")
    func tolerant() throws {
        let defaults = try GeneratorModelTests.defaults()
        // 120.7 is a number but not a whole one: `intValue` would truncate it to a choice (review round 1).
        for value: Any in [0, -1, 7, 86_400, "120", Data([1]), true, 120.7, 300.9] {
            defaults.set(value, forKey: ClipboardLifetime.key)
            #expect(ClipboardLifetime.stored(in: defaults) == .standard, "\(value)")
        }
    }

    @Test("The text says the chosen duration in the given language (en, fr)")
    func text() {
        let english = Locale(identifier: "en")
        let french = Locale(identifier: "fr")
        #expect(ClipboardLifetime.allCases.map { Self.spaced($0.text(locale: english)) }
            == ["30 seconds", "1 minute", "2 minutes", "5 minutes"])
        #expect(ClipboardLifetime.allCases.map { Self.spaced($0.text(locale: french)) }
            == ["30 secondes", "1 minute", "2 minutes", "5 minutes"])
    }

    /// Any Unicode space becomes a plain one: which space separates number and unit is CLDR data that changes with
    /// the OS and the region (`fr`: no-break space before "secondes" only; `fr_CA`: the reverse; review round 1).
    static func spaced(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { $0.properties.isWhitespace ? " " : $0 }))
    }
}

#if os(iOS)
import UIKit

@MainActor
@Suite("Secure pasteboard: lifetime")
struct SecurePasteboardLifetimeTests {
    @Test("The expiry passed to the pasteboard follows the stored choice")
    func expiry() throws {
        let defaults = try GeneratorModelTests.defaults()
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        #expect(SecurePasteboard.options(now: now, defaults: defaults)[.expirationDate] as? Date == now.addingTimeInterval(60))
        ClipboardLifetime.fiveMinutes.store(in: defaults)
        #expect(SecurePasteboard.options(now: now, defaults: defaults)[.expirationDate] as? Date == now.addingTimeInterval(300))
        #expect(SecurePasteboard.options(now: now, defaults: defaults)[.localOnly] as? Bool == true)
    }

    @Test("The footer text follows the stored choice")
    func footerText() throws {
        let defaults = try GeneratorModelTests.defaults()
        let english = Locale(identifier: "en")
        #expect(ClipboardLifetimeTests.spaced(SecurePasteboard.lifetimeText(defaults: defaults, locale: english))
            == "1 minute")
        ClipboardLifetime.thirtySeconds.store(in: defaults)
        #expect(ClipboardLifetimeTests.spaced(SecurePasteboard.lifetimeText(defaults: defaults, locale: english))
            == "30 seconds")
    }

    @Test("A copy expires after the stored choice: copied 200 s ago, 5 min still holds it, 2 min has cleared it")
    func copyUsesStoredChoice() throws {
        // Observed behaviour, not a documented guarantee: the iPhone 17 simulator (iOS 27.2) drops an item whose
        // `.expirationDate` is already past at once (30 times out of 30, review round 1); the UIKit doc quoted in
        // `SecurePasteboard` says only that the system removes the items at that date. Kept: the only test of copy's
        // store. If an OS update breaks it, `SecurePasteboardLifetimeTests.expiry` still checks the options.
        let defaults = try GeneratorModelTests.defaults()
        let past = Date.now.addingTimeInterval(-200)
        let value = "test-\(UUID().uuidString)"
        ClipboardLifetime.fiveMinutes.store(in: defaults)
        #expect(SecurePasteboard.copy(value, now: past, defaults: defaults))
        #expect(UIPasteboard.general.string == value, "5 min after a copy 200 s ago: still there")
        ClipboardLifetime.twoMinutes.store(in: defaults)
        #expect(SecurePasteboard.copy(value, now: past, defaults: defaults))
        #expect(UIPasteboard.general.string == nil, "2 min after a copy 200 s ago: expired")
        UIPasteboard.general.items = []
    }
}
#endif
