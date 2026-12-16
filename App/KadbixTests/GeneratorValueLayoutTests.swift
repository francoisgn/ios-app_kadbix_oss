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

    /// The `UIScrollView`s under a view.
    static func scrollViews(in view: UIView) -> Int {
        (view is UIScrollView ? 1 : 0) + view.subviews.reduce(0) { $0 + scrollViews(in: $1) }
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
        let host = UIHostingController(rootView: GeneratorView(model: model, purpose: .copy).dynamicTypeSize(size))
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

    @Test("Real Form, default size: the row of 8 characters or 3 words is the longest output's height (#229)")
    func rowHoldsLongest() async throws {
        for options in [Options.random(8), .passphrase(3)] {
            for screen in Self.screens {
                // Typed: a closure passed to a `@MainActor` function parameter must be `@MainActor` itself (Swift 6).
                let measure: @MainActor (UIView, GeneratorModel) throws -> (row: CGFloat, template: CGFloat) = { view, model in
                    // The Form's rows are collection view cells; the value is the first row of its second section.
                    let collection = try #require(Self.collectionView(in: view), "the Form is a UICollectionView")
                    let attributes = try #require(
                        collection.collectionViewLayout.layoutAttributesForItem(at: IndexPath(item: 0, section: 1)))
                    // The template at the row's full width: a lower bound of its height at the text's narrower width.
                    let template = Self.height(model.reservedValue, width: attributes.frame.width, size: .large)
                    return (attributes.frame.height, template)
                }
                let got = try await Self.onScreen(
                    options, width: screen.width, height: screen.height, size: .large, measure: measure)
                #expect(got.row >= got.template,
                        "\(options), \(screen.width)×\(screen.height): the row is shorter than the longest output")
            }
        }
    }

    @Test("In the real Form, an inner scroll view only at accessibility sizes and only for a value taller than the cap (#229)")
    func noInnerScroll() async throws {
        // iPhone-sized windows. At the default size, the longest value adds no scroll view to the shortest; at AX5
        // the capped room scrolls the longest value, and 8 characters are no scroll view (option B). Three random words
        // may take 5 lines and scroll at AX5 on a 375-point screen (review round 3), so their count is not compared.
        let pairs: [(Options, Options)] = [(.random(8), .random(128)), (.passphrase(3), .passphrase(20))]
        for (short, long) in pairs {
            for size in Self.sizes {
                for screen in Self.screens {
                    let count: @MainActor (UIView, GeneratorModel) -> Int = { view, _ in Self.scrollViews(in: view) }
                    let few = try await Self.onScreen(
                        short, width: screen.width, height: screen.height, size: size, measure: count)
                    let many = try await Self.onScreen(
                        long, width: screen.width, height: screen.height, size: size, measure: count)
                    if size.isAccessibilitySize {
                        guard short.alwaysFitsUnderTheCap else { continue }
                        #expect(many > few, "\(long), \(size), \(screen.width)×\(screen.height): scrolled inside the cap")
                    } else {
                        #expect(many == few, "\(long), \(size), \(screen.width)×\(screen.height): only the form's scroll views")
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
        for (short, long) in pairs {
            for screen in Self.screens {
                let few = try await Self.onScreen(
                    short, width: screen.width, height: screen.height, size: .accessibility5, measure: Self.cappedRow)
                let many = try await Self.onScreen(
                    long, width: screen.width, height: screen.height, size: .accessibility5, measure: Self.cappedRow)
                let place = "\(short) / \(long), \(screen.width)×\(screen.height)"
                // 8 characters always fit under the cap; 3 random words may not (review round 3): only the row's height.
                if short.alwaysFitsUnderTheCap { #expect(few.inner == nil, "\(place): a value that fits is no scroll view") }
                // The longest value scrolls inside the area: that scroll view's height is the area's.
                let area = try #require(many.inner, "\(place): the longest value scrolls inside the cap")
                #expect(abs(area - many.visible / 2) <= 1, "\(place): the area is half the visible height")
                #expect(area < many.template, "\(place): capped under the longest output")
                #expect(abs(few.row - many.row) <= 1, "\(place): the row keeps one height, no jump")
            }
        }
    }
}

/// Hosting helpers of the real-Form tests (#229), out of the suite's body.
@MainActor
extension GeneratorValueLayoutTests {
    /// The options of each mode at its shortest and longest: 8 and 128 characters; 3 and 20 words, with a separator
    /// and a digit.
    enum Options: CustomStringConvertible {
        case random(Int)
        case passphrase(Int)

        @MainActor func apply(to model: GeneratorModel) {
            switch self {
            case .random(let length):
                model.mode = .random
                model.random.length = length
            case .passphrase(let words):
                model.mode = .passphrase
                model.passphrase = PassphraseOptions(wordCount: words, separator: "-", includeDigit: true)
            }
        }

        /// Whether this short value fits under the AX5 cap whatever is drawn: 8 characters do; 3 random words can take
        /// 5 lines on a 375-point screen and scroll.
        var alwaysFitsUnderTheCap: Bool {
            switch self {
            case .random: true
            case .passphrase: false
            }
        }

        var description: String {
            switch self {
            case .random(let length): "\(length) characters"
            case .passphrase(let words): "\(words) words"
            }
        }
    }

    /// The `UIScrollView`s under a view, the view itself included.
    static func innerScrollViews(in view: UIView) -> [UIScrollView] {
        let own: [UIScrollView] = if let scroll = view as? UIScrollView { [scroll] } else { [] }
        return own + view.subviews.flatMap { innerScrollViews(in: $0) }
    }

    /// The value's row in the hosted Form at AX5: its height, the height of the scroll view inside it (nil when there
    /// is none), the Form's visible height (its bounds less its adjusted insets) and the template's height at the
    /// row's full width (a lower bound of the uncapped room).
    struct CappedRow {
        let row: CGFloat
        let inner: CGFloat?
        let visible: CGFloat
        let template: CGFloat
    }

    static func cappedRow(_ view: UIView, _ model: GeneratorModel) throws -> CappedRow {
        let collection = try #require(Self.collectionView(in: view), "the Form is a UICollectionView")
        let index = IndexPath(item: 0, section: 1)
        let attributes = try #require(collection.collectionViewLayout.layoutAttributesForItem(at: index))
        let cell = try #require(collection.cellForItem(at: index), "the value's row is on screen")
        let inner = Self.innerScrollViews(in: cell).first?.frame.height
        let insets = collection.adjustedContentInset
        let template = Self.height(model.reservedValue, width: attributes.frame.width, size: .accessibility5)
        return CappedRow(
            row: attributes.frame.height, inner: inner, visible: collection.bounds.height - insets.top - insets.bottom,
            template: template)
    }
}
#endif
