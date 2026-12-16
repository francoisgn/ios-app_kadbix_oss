// SPDX-License-Identifier: MPL-2.0
import Foundation
import SwiftUI
import Testing
@testable import Kadbix

/// #228 (owner feedback F34): the copy and eye buttons of a field (#167, #216) drew the yellow tint on a light grey
/// `.bordered` capsule, on the light grey card of filled fields, and could not be read. brand.colors
/// (docs/DECISIONS.md): yellow is never a glyph on a light background. The buttons now draw a neutral label colour,
/// with no capsule, and keep a 44 × 44 pt hit area (HIG Buttons: "a hit region of at least 44x44 pt").
@MainActor
@Suite("Entry button contrast", .timeLimit(.minutes(1)))
struct EntryButtonContrastTests {
    static let controls = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Kadbix/Views/EntryValueControls.swift")

    /// What the controls' source must hold (count) or must not hold (count 0): deleting a line, or bringing back the
    /// tinted capsule, turns the test red.
    struct Rule {
        let pattern: String
        let count: Int
        let why: String

        init(_ pattern: String, _ count: Int, _ why: String) {
            self.pattern = pattern
            self.count = count
            self.why = why
        }
    }

    static let rules: [Rule] = [
        Rule(#"\.buttonStyle\(\.(bordered|borderedProminent|borderless|automatic|glass\w*)\)"#, 0,
             "no system style that draws the app tint"),
        Rule(#"\.tint\(|AccentColor|accentColor"#, 0, "no tint set on the controls"),
        Rule(#"\.buttonStyle\(CardIconButtonStyle\(\)\)"#, 2, "both the copy and the eye button use the card style"),
        Rule(#"static let glyph: Color = \.primary"#, 1, "the glyph is the label colour"),
        Rule(#"\.foregroundStyle\(Self\.glyph\)"#, 1, "the style draws the glyph in that colour"),
        Rule(#"\.frame\(minWidth: 44, minHeight: 44\)\s*\.contentShape\(Rectangle\(\)\)"#, 1,
             "a 44 × 44 pt hit area, all of it tappable")
    ]

    @Test("The copy and eye buttons draw a neutral glyph, never the yellow tint, on a 44 × 44 pt hit area")
    func neutralGlyphInSource() throws {
        let text = try String(contentsOf: Self.controls, encoding: .utf8)
        for rule in Self.rules {
            #expect(text.matches(of: try Regex(rule.pattern)).count == rule.count, "\(rule.why)")
        }
    }

    /// The class, not the instance (#228): every Swift file of the app and its extensions. A system `.bordered` or
    /// `.borderless` button draws its label in the app tint, the brand yellow, on a light card; each one must set the
    /// label colour right after its style (as the generator's buttons, F10, #132). `.borderedProminent` would put a
    /// white or yellow label on a yellow fill: the one prominent action goes through `kadbixPrimaryAction()`.
    static func appSources() throws -> [URL] {
        let app = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var files: [URL] = []
        for folder in ["Kadbix", "AutoFill"] {
            let enumerator = try #require(FileManager.default.enumerator(
                at: app.appending(path: folder), includingPropertiesForKeys: nil))
            for case let url as URL in enumerator where url.pathExtension == "swift" { files.append(url) }
        }
        return files
    }

    @Test("No system button style draws the yellow tint as a label anywhere in the app")
    func noTintedLabelInApp() throws {
        let files = try Self.appSources()
        #expect(files.count > 20, "the sweep reads the app's sources")
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let tinted = text.matches(of: try Regex(#"\.buttonStyle\(\.(bordered|borderless)\)"#)).count
            let neutral = text.matches(of: try Regex(#"\.buttonStyle\(\.(bordered|borderless)\)\s*\.foregroundStyle\(\.primary\)"#))
                .count
            #expect(tinted == neutral, "\(file.lastPathComponent): a bordered or borderless button without the label colour")
            #expect(text.matches(of: try Regex(#"\.buttonStyle\(\.borderedProminent\)"#)).isEmpty,
                    "\(file.lastPathComponent): a prominent button outside kadbixPrimaryAction()")
        }
    }

    @Test("The editor's icon button next to the password uses the card style, its Clear button the label colour")
    func editorButtons() throws {
        let editor = Self.controls.deletingLastPathComponent().appending(path: "EntryEditorView.swift")
        let text = try String(contentsOf: editor, encoding: .utf8)
        #expect(text.matches(of: try Regex(#"Button\("Generate Password"[^\n]*\n\s*\.buttonStyle\(CardIconButtonStyle\(\)\)"#))
            .count == 1, "Generate Password")
        #expect(text.matches(of: try Regex(#"Button\("Clear", action: clear\)\s*\.buttonStyle\(\.bordered\)\s*"#
            + #"\.foregroundStyle\(\.primary\)"#)).count == 1, "Clear")
    }

    /// WCAG 2.2 relative luminance and contrast ratio (https://www.w3.org/TR/WCAG22/#dfn-relative-luminance,
    /// https://www.w3.org/TR/WCAG22/#dfn-contrast-ratio), on the colour composited over an opaque background.
    static func contrast(_ glyph: Color, on card: Color, _ scheme: ColorScheme) -> Double {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let back = card.resolve(in: environment), front = glyph.resolve(in: environment)
        func channel(_ value: Float, _ alpha: Float, _ under: Float) -> Double {
            let mixed = Double(value * alpha + under * (1 - alpha))
            return mixed <= 0.04045 ? mixed / 12.92 : pow((mixed + 0.055) / 1.055, 2.4)
        }
        func luminance(_ color: Color.Resolved, over under: Color.Resolved) -> Double {
            0.2126 * channel(color.red, color.opacity, under.red) + 0.7152 * channel(color.green, color.opacity, under.green)
                + 0.0722 * channel(color.blue, color.opacity, under.blue)
        }
        let lighter = max(luminance(front, over: back), luminance(back, over: back))
        let darker = min(luminance(front, over: back), luminance(back, over: back))
        return (lighter + 0.05) / (darker + 0.05)
    }

    @Test("The glyph reaches 4.5:1 on the filled-field card, light and dark")
    func glyphContrast() {
        for scheme in [ColorScheme.light, .dark] {
            let ratio = Self.contrast(CardIconButtonStyle.glyph, on: EntryDetailView.filledBackground(scheme), scheme)
            #expect(ratio >= 4.5, "\(scheme): \(ratio):1")
        }
    }

    @Test("The old yellow glyph fails the same measure (the test can see the bug)")
    func yellowFails() {
        // AccentColor light, #FFB703 (docs/DESIGN.md).
        let yellow = Color(red: 0xFF / 255, green: 0xB7 / 255, blue: 0x03 / 255)
        #expect(Self.contrast(yellow, on: EntryDetailView.filledBackground(.light), .light) < 3)
    }
}
