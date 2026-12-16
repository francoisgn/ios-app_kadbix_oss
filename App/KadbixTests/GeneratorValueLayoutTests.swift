// SPDX-License-Identifier: MPL-2.0
#if os(iOS)
import SwiftUI
import Testing
import UIKit
// Testable: `WordList(words:)` is internal to the engine.
@testable import KDBXKit
@testable import Kadbix

/// The generator's value area, rendered for real (#219): the height its template reserves holds every value of the
/// mode, so nothing below moves. The evidence that the renderer honours the word joiner (U+2060), which the engine's
/// wrap model only assumes: if it is ignored, `joinerHonoured` fails.
@MainActor
@Suite("Generator value layout (rendered)", .timeLimit(.minutes(1)))
struct GeneratorValueLayoutTests {
    /// A deterministic generator (SplitMix64: Steele, Lea, Flood, OOPSLA 2014), as in the engine's generator tests.
    struct SplitMix64: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }

    static let sizes: [DynamicTypeSize] = [.large, .accessibility5]
    static let widths: [CGFloat] = [300, 350]

    /// The height SwiftUI gives `view` at this width.
    static func height(of view: some View, width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        let host = UIHostingController(rootView: view.dynamicTypeSize(size))
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    /// The height of one string in the value's font.
    static func height(_ text: String, width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        height(of: Text(verbatim: text).font(GeneratorView.valueFont), width: width, size: size)
    }

    /// The generator's own layout: `value` over the hidden `template`.
    static func area(_ template: String, _ value: String, width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        height(of: GeneratorView.reserving(template) { Text(verbatim: value) }, width: width, size: size)
    }

    /// One character's advance in the value's (monospaced) font, from 10 of them on one line.
    static func advance(size: DynamicTypeSize) -> CGFloat {
        let view = Text(verbatim: String(repeating: "W", count: 10)).font(GeneratorView.valueFont).fixedSize()
        let host = UIHostingController(rootView: view.dynamicTypeSize(size))
        return host.sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)).width / 10
    }

    @Test("The word joiner is honoured: a value that wraps early at its hyphens takes the template's lines once joined")
    func joinerHonoured() {
        // 128 characters in runs of ten ending with a hyphen, on lines 15.5 characters wide: plain, each line breaks
        // after a hyphen and holds 10 (13 lines); joined, it wraps by character like the template (9 lines).
        let plain = String(repeating: "wwwwwwwww-", count: 12) + String(repeating: "w", count: 8)
        let template = GeneratorLayout.withoutLineBreaks(GeneratorLayout.longestRandom)
        let width = Self.advance(size: .large) * 15.5
        let reserved = Self.height(template, width: width, size: .large)
        #expect(Self.height(GeneratorLayout.longestRandom, width: width, size: .large) == reserved,
                "the joiners take no room: the joined template is as tall as the plain one")
        #expect(Self.height(plain, width: width, size: .large) > reserved, "the renderer breaks after a hyphen")
        #expect(Self.height(GeneratorLayout.withoutLineBreaks(plain), width: width, size: .large) == reserved,
                "joined, the value must wrap like the template: the joiner is ignored otherwise")
    }

    @Test("Password: symbols only, 4 and 128 characters (with - / ?), the area keeps the template's height")
    func passwordArea() throws {
        let template = GeneratorLayout.withoutLineBreaks(GeneratorLayout.longestRandom)
        let symbols = RandomPasswordOptions(length: 128, symbols: true)
        var generator = SplitMix64(state: 128)
        var values: [String] = []
        for _ in 0..<10 { values.append(try PasswordGenerator.random(symbols, using: &generator).display) }
        values.append(GeneratorLayout.withoutLineBreaks(String(String(repeating: "-/?", count: 43).dropLast())))
        values.append(try PasswordGenerator.random(RandomPasswordOptions(length: 4, symbols: true), using: &generator).display)
        for size in Self.sizes {
            for width in Self.widths {
                let reserved = Self.height(template, width: width, size: size)
                for value in values {
                    #expect(Self.height(value, width: width, size: size) <= reserved, "\(size) \(width)")
                    #expect(Self.area(template, value, width: width, size: size) == reserved, "\(size) \(width)")
                }
            }
        }
    }

    @Test("Passphrase: 3 and 20 words, every separator, hyphenated words included: the area keeps the template's height")
    func passphraseArea() throws {
        let eff = try WordList.effLarge()
        // The four hyphenated EFF words and a word of the longest length, so that they show up in 20 words.
        let hyphenated = WordList(words: ["drop-down", "felt-tip", "t-shirt", "yo-yo", "abcdefghi"])
        // Seeded, so that a failure replays: the same words every run.
        var generator = SplitMix64(state: 219)
        for separator in ["-", " ", ".", "_", ""] {
            for digit in [false, true] {
                let short = PassphraseOptions(wordCount: 3, separator: separator, includeDigit: digit)
                let long = PassphraseOptions(wordCount: 20, separator: separator, includeDigit: digit)
                let template = GeneratorLayout.longestPassphrase(long, longestWordLength: eff.longestWordLength)
                let values = [
                    try PasswordGenerator.passphrase(short, words: eff, using: &generator).display,
                    try PasswordGenerator.passphrase(long, words: eff, using: &generator).display,
                    try PasswordGenerator.passphrase(long, words: hyphenated, using: &generator).display
                ]
                for size in Self.sizes {
                    for width in Self.widths {
                        let reserved = Self.height(template, width: width, size: size)
                        for value in values {
                            #expect(Self.area(template, value, width: width, size: size) == reserved,
                                    "separator \"\(separator)\", digit \(digit), \(size), \(width)")
                        }
                    }
                }
            }
        }
    }

    /// The height the area takes when its row proposes `proposed`, less than the template needs: what a `Form` row
    /// under a cap gave it on the device (#229).
    static func area(_ template: String, _ value: String, width: CGFloat, proposed: CGFloat, size: DynamicTypeSize) -> CGFloat {
        let view = GeneratorView.reserving(template) { GeneratorView.valueText(Text(verbatim: value)) }
        let host = UIHostingController(rootView: view.dynamicTypeSize(size))
        return host.sizeThatFits(in: CGSize(width: width, height: proposed)).height
    }

    @Test("A short value keeps the template's height even when its row proposes less: never the shortest output's (#229)")
    func areaHoldsTemplateHeight() throws {
        let template = GeneratorLayout.withoutLineBreaks(GeneratorLayout.longestRandom)
        var generator = SplitMix64(state: 229)
        let short = try PasswordGenerator.random(RandomPasswordOptions(length: 8, symbols: true), using: &generator).display
        for size in Self.sizes {
            for width in Self.widths {
                let reserved = Self.height(template, width: width, size: size)
                let shortHeight = Self.height(short, width: width, size: size)
                try #require(shortHeight < reserved, "8 characters take fewer lines than 128")
                #expect(Self.area(template, short, width: width, proposed: shortHeight, size: size) == reserved,
                        "\(size) \(width): the area is the template's natural height, whatever its row proposes")
            }
        }
    }

    /// The `UIScrollView`s under a view.
    static func scrollViews(in view: UIView) -> Int {
        (view is UIScrollView ? 1 : 0) + view.subviews.reduce(0) { $0 + scrollViews(in: $1) }
    }

    /// The scroll views of the whole generator screen, in a `Form`, hosted in a window of this size with a value of
    /// `length` characters, once its layout has settled (every measure taken: 1 s of layout passes).
    static func screenScrollViews(length: Int, width: CGFloat, height: CGFloat, size: DynamicTypeSize) async throws -> Int {
        let name = "generator-layout-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let model = GeneratorModel(defaults: defaults)
        model.mode = .random
        model.random.length = length
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        defer { window.isHidden = true }
        let host = UIHostingController(rootView: GeneratorView(model: model, purpose: .copy).dynamicTypeSize(size))
        window.rootViewController = host
        window.isHidden = false
        let settled = ContinuousClock.now.advanced(by: .seconds(1))
        while ContinuousClock.now < settled {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        return scrollViews(in: host.view)
    }

    @Test("In the real Form, 128 characters add no scroll view to 8: the value is never scrolled inside its area (#229)")
    func noInnerScroll() async throws {
        // iPhone-sized windows; at AX5 the 128-character room is taller than the screen: the form scrolls, not the area.
        for size in Self.sizes {
            for (width, height) in [(CGFloat(375), CGFloat(667)), (390, 844)] {
                let short = try await Self.screenScrollViews(length: 8, width: width, height: height, size: size)
                let long = try await Self.screenScrollViews(length: 128, width: width, height: height, size: size)
                #expect(long == short, "\(size) \(width)×\(height): only the form's own scroll views")
            }
        }
    }
}
#endif
