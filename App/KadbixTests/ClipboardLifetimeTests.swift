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
        for value: Any in [0, -1, 7, 86_400, "120", Data([1]), true] {
            defaults.set(value, forKey: ClipboardLifetime.key)
            #expect(ClipboardLifetime.stored(in: defaults) == .standard, "\(value)")
        }
    }

    @Test("The text says the chosen duration")
    func text() {
        #expect(ClipboardLifetime.twoMinutes.text != ClipboardLifetime.standard.text)
        #expect(!ClipboardLifetime.thirtySeconds.text.isEmpty)
    }
}

#if os(iOS)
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
}
#endif
