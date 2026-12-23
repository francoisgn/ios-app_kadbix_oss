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
@Suite("Generator value layout (rendered)", .timeLimit(.minutes(2)))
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

    /// Hosts the whole generator screen (its `Form`) with these options in a window of this size, lets its layout
    /// settle (1 s of layout passes, so that any measure is taken) and returns `measure` of it.
    static func onScreen<T>(
        _ options: Options, width: CGFloat, height: CGFloat, size: DynamicTypeSize,
        measure: @MainActor (UIView, GeneratorModel) throws -> T
    ) async throws -> T {
        let name = "generator-layout-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let model = GeneratorModel(defaults: defaults)
        if case .passphrase = options { try #require(model.hasWordList, "the EFF list is in the test host") }
        options.apply(to: model)
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        defer { window.isHidden = true }
        // Active, as on screen: in the test host the scene is not, and the value would be masked (12 bullets,
        // `GeneratorView.shown`), the same two lines whatever the options (#229, Mac run of 6bf0b2c).
        let screen = GeneratorView(model: model, purpose: .copy).environment(\.scenePhase, .active).dynamicTypeSize(size)
        let host = UIHostingController(rootView: screen)
        window.rootViewController = host
        window.isHidden = false
        let settled = ContinuousClock.now.advanced(by: .seconds(1))
        while ContinuousClock.now < settled {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        return try measure(host.view, model)
    }

    static func collectionView(in view: UIView) -> UICollectionView? {
        if let collection = view as? UICollectionView { return collection }
        return view.subviews.lazy.compactMap(collectionView(in:)).first
    }

    static let screens: [(width: CGFloat, height: CGFloat)] = [(375, 667), (390, 844)]

    @Test("Real Form, default size: the rows of 8 and 128 characters, 3 and 20 words, are one height, the longest output's (#229)")
    func rowHoldsLongest() async throws {
        let pairs: [(Options, Options)] = [(.random(8), .random(128)), (.passphrase(3), .passphrase(20))]
        let scan: @MainActor (UIView, GeneratorModel) -> Scan = { view, model in Self.scan(view, model, size: .large) }
        for (short, long) in pairs {
            for screen in Self.screens {
                let few = try await Self.onScreen(
                    short, width: screen.width, height: screen.height, size: .large, measure: scan)
                let many = try await Self.onScreen(
                    long, width: screen.width, height: screen.height, size: .large, measure: scan)
                let place = "\(short) / \(long), \(screen.width)×\(screen.height)"
                let (shortRow, longRow) = (few.row ?? 0, many.row ?? 0)
                // The template at the row's full width: a lower bound of its height at the text's narrower width.
                #expect(shortRow >= few.template, "\(place): the short row holds the longest output; got \(few)")
                #expect(abs(shortRow - longRow) <= 1, "\(place): one row height; got \(few) / \(many)")
            }
        }
    }

    @Test("In the real Form, an inner scroll view only at accessibility sizes, and it scrolls only a value taller than the cap (#229)")
    func noInnerScroll() async throws {
        // iPhone-sized windows. At the default size, no scroll view in the value's row; at AX5 the capped room scrolls
        // the longest value (its content taller than it), and 8 characters are no scroll view (option B).
        // Three random words may take 5 lines and scroll at AX5 on a 375-point screen (review round 3): not compared.
        let pairs: [(Options, Options)] = [(.random(8), .random(128)), (.passphrase(3), .passphrase(20))]
        for (short, long) in pairs {
            for size in Self.sizes {
                for screen in Self.screens {
                    let scan: @MainActor (UIView, GeneratorModel) -> Scan = { view, model in
                        Self.scan(view, model, size: size)
                    }
                    let few = try await Self.onScreen(
                        short, width: screen.width, height: screen.height, size: size, measure: scan)
                    let many = try await Self.onScreen(
                        long, width: screen.width, height: screen.height, size: size, measure: scan)
                    let place = "\(size), \(screen.width)×\(screen.height)"
                    let (shortRoom, longRoom) = (few.room, many.room)
                    if size.isAccessibilitySize {
                        #expect(longRoom.map { $0.content > $0.height + 1 } == true,
                                "\(place): \(long) scrolls inside the cap; got \(many)")
                        guard short.alwaysFitsUnderTheCap else { continue }
                        #expect(shortRoom == nil, "\(place): \(short) fits, no scroll view; got \(few)")
                    } else {
                        #expect(shortRoom == nil && longRoom == nil, "\(place): no scroll view in the row; got \(few) / \(many)")
                    }
                }
            }
        }
    }

    @Test("Accessibility sizes: the capped room is min(template, cap) tall, the same for 8 and 128 characters (option B)")
    func cappedRoomHeight() throws {
        let template = GeneratorLayout.withoutLineBreaks(GeneratorLayout.longestRandom)
        var generator = SplitMix64(state: 2291)
        let values = try [8, 128].map {
            try PasswordGenerator.random(RandomPasswordOptions(length: $0, symbols: true), using: &generator).display
        }
        for width in Self.widths {
            let reserved = Self.height(template, width: width, size: .accessibility5)
            try #require(reserved > 422, "at AX5 the 128-character template is taller than half a 390×844 screen")
            // Half an iPhone 390×844 screen, below the template at AX5; and a cap the template fits under.
            for cap in [CGFloat(422), reserved + 100] {
                for value in values {
                    let view = GeneratorView.cappedRoom(template, cap: cap) { GeneratorView.valueText(Text(verbatim: value)) }
                    #expect(Self.height(of: view, width: width, size: .accessibility5) == min(reserved, cap),
                            "\(width), cap \(cap), \(value.count) characters")
                }
            }
        }
    }

    @Test("In the real Form at AX5, the value area is the cap, half the visible height, for 8 and 128 characters, 3 and 20 words")
    func rowCappedAtAccessibilitySizes() async throws {
        let pairs: [(Options, Options)] = [(.random(8), .random(128)), (.passphrase(3), .passphrase(20))]
        let scan: @MainActor (UIView, GeneratorModel) -> Scan = { view, model in
            Self.scan(view, model, size: .accessibility5)
        }
        for (short, long) in pairs {
            for screen in Self.screens {
                let few = try await Self.onScreen(
                    short, width: screen.width, height: screen.height, size: .accessibility5, measure: scan)
                let many = try await Self.onScreen(
                    long, width: screen.width, height: screen.height, size: .accessibility5, measure: scan)
                let place = "\(short) / \(long), \(screen.width)×\(screen.height)"
                // Every check records and goes on (no #require): the log shows all the measures of a failing run.
                #expect(few.row != nil && many.row != nil, "\(place): the value's row is laid out; got \(few) / \(many)")
                let (shortRow, longRow) = (few.row ?? 0, many.row ?? 0)
                #expect(abs(shortRow - longRow) <= 1, "\(place): one row height, no jump; got \(few) / \(many)")
                #expect(longRow < many.template, "\(place): the row is capped under the longest output; got \(many)")
                // 8 characters always fit under the cap; 3 random words may not (review round 3): only the row's height.
                // Values computed before the macro: #expect captures a call's arguments (CI on e23beff).
                let (shortRoom, longRoom) = (few.room, many.room)
                if short.alwaysFitsUnderTheCap {
                    #expect(shortRoom == nil, "\(place): a value that fits is no scroll view; got \(few)")
                }
                // The room is the scroll view in the value's row: its height is the area's, its content the value's.
                #expect(longRoom.map { $0.content > $0.height + 1 } == true,
                        "\(place): the longest value scrolls inside the cap; got \(many)")
                let area = longRoom?.height ?? 0
                #expect(abs(area - many.visible / 2) <= 1, "\(place): the area is half the visible height; got \(many)")
            }
        }
    }
}
#endif
