// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import SwiftUI
import Testing
#if os(iOS)
import UIKit
#endif
@testable import Kadbix

/// The generator screen's layout and colour rules, read from its sources like `DesignSystemTests`: the value keeps
/// one height per mode (#219), and its controls take one adaptive tint, never a strength colour (#221, #230).
@Suite("Generator design")
struct GeneratorDesignTests {
    static func source(_ path: String) throws -> String {
        let text = try String(contentsOf: DesignSystemTests.app.appending(path: path), encoding: .utf8)
        // Comments removed: a rule stated in a comment is not a rule applied.
        return text.replacing(try Regex(#"//[^\n]*"#), with: "")
    }

    static func count(_ pattern: String, in text: String) throws -> Int { try DesignSystemTests.count(pattern, in: text) }

    @Test("The value sits at the top of its mode's longest output, drawn hidden in the same font (#219)")
    func reservedHeight() throws {
        let view = try Self.source("Kadbix/Views/GeneratorView.swift")
        // Template and value share a top-leading ZStack, so the area is as tall as the taller of the two: the template.
        // `GeneratorValueLayoutTests` measures that layout (`reserving`); here, that the screen uses it with the template.
        let stack = #"ZStack\(alignment: \.topLeading\) \{\s*Text\(verbatim: template\)\s*\.hidden\(\)"#
            + #"\s*\.accessibilityHidden\(true\)\s*value\(\)\s*\}\s*\.font\(valueFont\)"#
        #expect(try Self.count(stack, in: view) == 1, "the hidden template, one font for both")
        #expect(try Self.count(#"static let valueFont = Font\.system\(\.title3, design: \.monospaced\)"#, in: view) == 1)
        // The value is drawn like its template (`display`, with joiners); VoiceOver reads the value itself.
        #expect(try Self.count(#"Text\(verbatim: Self\.shown\(model\.generated\.display, phase: scenePhase\)\)"#, in: view) == 1)
        #expect(try Self.count(#"\.accessibilityValue\(Text\(verbatim: Self\.shown\(model\.generated\.value, "#, in: view) == 1)
        #expect(try Self.count(#"\.display\b"#, in: view) == 1, "nothing else gets the joined value")
        // At every text size the area is capped at half the visible height (review round 1), but only once measured: the
        // first layout is the natural one, never a collapsed area (round 2). The row's height comes from the template;
        // whether it scrolls comes from the visible value alone, so a short value under a tall template is not a
        // scroll view taking the form's drags (CodeRabbit on #224). `GeneratorValueLayoutTests` checks `fitOrScroll`.
        #expect(try Self.count(#"isAccessibilitySize"#, in: view) == 0, "no size gate on the cap")
        #expect(try Self.count(#"@State private var valueHeight: CGFloat\?\n"#, in: view) == 1, "nil until measured")
        let capped = #"if let natural = valueHeight \{\s*Self\.fitOrScroll\(visibleValue\)\s*"#
            + #"\.containerRelativeFrame\(\.vertical, alignment: \.topLeading\) \{ length, _ in min\(length / 2, natural\) \}"#
        #expect(try Self.count(capped, in: view) == 1, "fit decided on the visible value, under the template's cap")
        let room = #"\.background\(alignment: \.topLeading\) \{ measured\(Self\.reserving\(model\.reservedValue\) \{ EmptyView\(\) \}\) \}"#
        #expect(try Self.count(room, in: view) == 1, "the template measured behind the value")
        let first = #"\} else \{\s*measured\(Self\.reserving\(model\.reservedValue\) \{ visibleValue \}\)\s*\}"#
        #expect(try Self.count(first, in: view) == 1, "no cap before the first measure")
        #expect(try Self.count(#"ViewThatFits\(in: \.vertical\) \{\s*value\s*ScrollView \{ value \}"#, in: view) == 1)
        #expect(try Self.count(#"\.fixedSize\(horizontal: false, vertical: true\)\s*\.onGeometryChange"#, in: view) == 1,
                "measured at its natural height, never squeezed")
    }

    /// A SwiftUI colour in a light or dark environment, as 8-bit sRGB components: `Color.Resolved`'s `red`, `green` and
    /// `blue` are already sRGB-encoded (the linear values are `linearRed`…), so they are scaled, not transformed.
    static func rgb(_ color: Color, _ scheme: ColorScheme) -> [Int] {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let resolved = color.resolve(in: environment)
        return [resolved.red, resolved.green, resolved.blue].map { Int(($0 * 255).rounded()) }
    }

    /// True when two 8-bit colours are the same colour up to a rounding step in one channel.
    static func same(_ lhs: [Int], _ rhs: [Int]) -> Bool { zip(lhs, rhs).allSatisfy { abs($0 - $1) <= 1 } }

    @Test("The controls' tint is dark grey in light mode and the brand yellow in dark mode, none of the strength colours (#230)")
    func controlTint() {
        // docs/DECISIONS.md generator.control_tint (2026-12-16): replaces the system blue of #221.
        #expect(Self.same(Self.rgb(ControlTint.color, .light), [0x3A, 0x3A, 0x3C]), "light: dark grey")
        #expect(Self.same(Self.rgb(ControlTint.color, .dark), [0xFF, 0xCB, 0x2E]), "dark: AccentColor's dark yellow")
        for scheme in [ColorScheme.light, .dark] {
            for strength in PasswordStrength.allCases {
                #expect(!Self.same(Self.rgb(ControlTint.color, scheme), Self.rgb(strength.color, scheme)), "\(strength), \(scheme)")
            }
        }
    }

    @Test("The strength meter never takes the brand yellow nor the controls' tint, at any level, light or dark (#230)")
    func strengthNotTint() {
        // Owner, #230: a meter that turns yellow at some level reads as a warning; one that keeps its colour is fine.
        for scheme in [ColorScheme.light, .dark] {
            let yellow = Self.rgb(Color("AccentColor"), scheme)
            #expect(yellow != [0, 0, 0], "the brand yellow is found in the asset catalog")
            for strength in PasswordStrength.allCases {
                let level = Self.rgb(strength.color, scheme)
                #expect(!Self.same(level, yellow), "\(strength), \(scheme): the brand yellow")
                #expect(!Self.same(level, Self.rgb(ControlTint.color, scheme)), "\(strength), \(scheme): the controls' tint")
            }
        }
    }

    #if os(iOS)
    /// A UIKit colour under a light or dark appearance, with or without Increase Contrast, as 8-bit sRGB components.
    static func rgb(_ color: UIColor, _ style: UIUserInterfaceStyle, contrast: UIAccessibilityContrast = .normal) -> [Int] {
        let traits = UITraitCollection { mutable in
            mutable.userInterfaceStyle = style
            mutable.accessibilityContrast = contrast
        }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        _ = color.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue, alpha].map { Int(($0 * 255).rounded()) }
    }

    @Test("UIKit gets the same tint, Increase Contrast included: a darker grey in light mode, the same yellow in dark (#230)")
    func controlTintUIKit() {
        let tint = ControlTint.uiColor
        #expect(Self.rgb(tint, .light) == [0x3A, 0x3A, 0x3C, 255])
        #expect(Self.rgb(tint, .dark) == [0xFF, 0xCB, 0x2E, 255])
        #expect(Self.rgb(tint, .light, contrast: .high) == [0x1C, 0x1C, 0x1E, 255])
        #expect(Self.rgb(tint, .dark, contrast: .high) == [0xFF, 0xCB, 0x2E, 255])
    }
    #endif

    @Test("The length slider takes the controls' tint, on the UIKit view and in SwiftUI (#221, #230)")
    func sliderTint() throws {
        let slider = try Self.source("Kadbix/Views/LengthSlider.swift")
        #expect(try Self.count(#"tintColor = ControlTint\.uiColor\b"#, in: slider) == 1, "the UIKit slider")
        #expect(try Self.count(#"LengthSliderBridge\([^\n]*\n\s*\.accessibilityLabel\([^\n]*\)\s*\.kadbixControlTint\(\)"#,
                               in: slider) == 1, "the iOS view")
        #expect(try Self.count(#"\{ Text\("Length"\) \}\s*\.kadbixControlTint\(\)"#, in: slider) == 1, "the macOS slider")
    }

    @Test("No marks on the length slider; the current level is named next to the length and read with it (#220)")
    func lengthLevel() throws {
        let slider = try Self.source("Kadbix/Views/LengthSlider.swift")
        let view = try Self.source("Kadbix/Views/GeneratorView.swift")
        // Owner decision « Niveau courant seul » (docs/DECISIONS.md generator.length_level): no landmarks, segments or
        // level names along the track, and never a strength colour on the slider (#221).
        #expect(try Self.count(#"(?i)\bmarks?\b|markViews|recommended|addSubview|insertSubview"#, in: slider) == 0,
                "nothing drawn along the track")
        #expect(try Self.count(#"(?i)strength"#, in: slider) == 0, "no strength colour or level on the slider itself")
        #expect(try Self.count(#"strength\.color"#, in: view) == 1, "the meter's bar only")
        // Next to the length: « 20 caractères · Très fort », the Stepper's own label, so it wraps at large text sizes.
        // Its room is the longest of every level's text at 128 characters, drawn hidden behind it (review round 1).
        let row = #"Stepper\(value: \$model\.random\.length, in: RandomPasswordOptions\.lengthRange\) \{\s*"#
            + #"ZStack\(alignment: \.topLeading\) \{\s*ForEach\(model\.lengthSummaryTemplates, id: \\\.self\) \{ template in\s*"#
            + #"Text\(verbatim: template\)\.hidden\(\)\.accessibilityHidden\(true\)\s*\}\s*"#
            + #"Text\(verbatim: model\.lengthSummary\(model\.random\.length\)\)\s*\}\s*\.monospacedDigit\(\)"#
        #expect(try Self.count(row, in: view) == 1, "the level next to the length, in the room of the longest one")
        #expect(try Self.count(#"\.accessibilityLabel\(Text\("Length"\)\)\s*"#
                               + #"\.accessibilityValue\(Text\(verbatim: model\.lengthSummary\(model\.random\.length, spoken: true\)\)\)"#,
                               in: view) == 1, "the stepper reads « Length, 20 characters, Very Strong »")
        // The slider reads the same, for any length VoiceOver moves it to (computed for that length, not read back).
        #expect(try Self.count(#"LengthSlider\(\s*length: \$model\.random\.length, range: RandomPasswordOptions\.lengthRange\s*\) \{ "#
                               + #"model\.lengthSummary\(\$0, spoken: true\) \}"#, in: view) == 1)
        #expect(try Self.count(#"override var accessibilityValue: String\? \{\s*get \{ valueText\(length\) \}"#,
                               in: slider) == 1, "iOS: the UIKit slider")
        #expect(try Self.count(#"\{ Text\("Length"\) \}\s*\.kadbixControlTint\(\)\s*"#
                               + #"\.accessibilityValue\(Text\(verbatim: valueText\(length\)\)\)"#,
                               in: slider) == 1, "macOS: the SwiftUI slider")
    }

    @Test("Every switch of the generator goes through one helper that gives it the controls' tint (#221)")
    func toggleTint() throws {
        let view = try Self.source("Kadbix/Views/GeneratorView.swift")
        #expect(try Self.count(#"\bToggle\("#, in: view) == 1, "one Toggle, in the helper")
        #expect(try Self.count(#"Toggle\(title, isOn: isOn\)\.kadbixControlTint\(\)"#, in: view) == 1)
        #expect(try Self.count(#"optionToggle\("#, in: view) == 5, "the helper, the group helper and three switches")
    }
}
