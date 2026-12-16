// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import SwiftUI
import Testing
@testable import Kadbix

/// The generator screen's layout and colour rules, read from its sources like `DesignSystemTests`: the value keeps
/// one height per mode (#219), and its controls take the system tint, never a strength colour (#221).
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
            + #"\s*\.fixedSize\(horizontal: false, vertical: true\)"#
        #expect(try Self.count(stack, in: view) == 1, "the hidden template, one font for both, at its natural height")
        #expect(try Self.count(#"static let valueFont = Font\.system\(\.title3, design: \.monospaced\)"#, in: view) == 1)
        // The value is drawn like its template (`display`, with joiners); VoiceOver reads the value itself.
        #expect(try Self.count(#"Text\(verbatim: Self\.shown\(model\.generated\.display, phase: scenePhase\)\)"#, in: view) == 1)
        #expect(try Self.count(#"\.accessibilityValue\(Text\(verbatim: Self\.shown\(model\.generated\.value, "#, in: view) == 1)
        #expect(try Self.count(#"\.display\b"#, in: view) == 1, "nothing else gets the joined value")
        // The area is the template's room and nothing else (#229): no cap, no measure, no inner scroll view. On the
        // device it was held at the shortest output's height; the suspected cause, unconfirmed, is the cap at half the
        // container inside the Form. At large text sizes the form scrolls, not the area (generator.value_height).
        let area = #"private var valueArea: some View \{\s*Self\.reserving\(model\.reservedValue\) \{ visibleValue \}\s*\}"#
        #expect(try Self.count(area, in: view) == 1, "the area is the template's room")
        for gone in [#"containerRelativeFrame"#, #"onGeometryChange"#, #"valueHeight"#, #"ScrollView"#,
                     #"ViewThatFits\(in: \.vertical\)"#] {
            #expect(try Self.count(gone, in: view) == 0, "\(gone): no cap, no measure, no inner scroll")
        }
    }

    @Test("The controls' tint is the system blue, none of the strength colours (#221)")
    func controlTint() {
        #expect(ControlTint.color == .blue)
        for strength in PasswordStrength.allCases {
            #expect(ControlTint.color != strength.color, "\(strength)")
        }
    }

    @Test("The length slider takes the controls' tint, on the UIKit view and in SwiftUI (#221)")
    func sliderTint() throws {
        let slider = try Self.source("Kadbix/Views/LengthSlider.swift")
        #expect(try Self.count(#"tintColor = UIColor\(ControlTint\.color\)"#, in: slider) == 1, "the UIKit slider")
        #expect(try Self.count(#"MarkedSlider\([^\n]*\n\s*\.accessibilityLabel\([^\n]*\)\s*\.kadbixControlTint\(\)"#,
                               in: slider) == 1, "the iOS view")
        #expect(try Self.count(#"\{ Text\("Length"\) \}\s*\.kadbixControlTint\(\)"#, in: slider) == 1, "the macOS slider")
    }

    @Test("Every switch of the generator goes through one helper that gives it the controls' tint (#221)")
    func toggleTint() throws {
        let view = try Self.source("Kadbix/Views/GeneratorView.swift")
        #expect(try Self.count(#"\bToggle\("#, in: view) == 1, "one Toggle, in the helper")
        #expect(try Self.count(#"Toggle\(title, isOn: isOn\)\.kadbixControlTint\(\)"#, in: view) == 1)
        #expect(try Self.count(#"optionToggle\("#, in: view) == 5, "the helper, the group helper and three switches")
    }
}
