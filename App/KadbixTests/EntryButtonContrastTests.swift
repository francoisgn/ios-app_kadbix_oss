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
        Rule(#"\.foregroundStyle\(CardIconButtonStyle\.glyph\)"#, 1, "the style draws the glyph in that colour"),
        Rule(#"@Environment\(\\\.isEnabled\) private var isEnabled"#, 1, "the style reads whether the button is enabled"),
        Rule(#"\.opacity\(configuration\.isPressed \? 0\.4 : isEnabled \? 1 : 0\.3\)"#, 1,
             "dimmed while pressed, more when disabled"),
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

    @Test("No bordered or borderless button of the app draws its label in the yellow tint")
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

    /// Every button of the entry and group screens, each classified: a button in a `Form` or `List` row with the
    /// default style draws its label in the app tint, so each in-row button is pinned with its neutral colour; toolbar,
    /// context-menu and swipe buttons are drawn by the system (left to the Mac screenshots, PR #231). A new button in
    /// these files changes the count and turns the test red until it is classified here.
    static let screenButtons: [(file: String, rules: [Rule])] = [
        ("EntryEditorView.swift", [
            Rule(#"Button\("Generate Password"[^\n]*\n\s*\.buttonStyle\(CardIconButtonStyle\(\)\)"#, 1,
                 "Generate Password: the card style"),
            Rule(#"Button\("Add Field", [^\n]*\n\s*\.foregroundStyle\(\.primary\)"#, 1, "Add Field: the label colour"),
            Rule(#"Button\("Clear", action: clear\)\s*\.buttonStyle\(\.bordered\)\s*\.foregroundStyle\(\.primary\)"#, 1,
                 "Clear: bordered, the label colour")
        ]),
        ("EntryDetailView.swift", [
            Rule(#"ToolbarItem\(placement: \.primaryAction\) \{\s*Button\("Edit"\)"#, 1, "Edit: a toolbar button"),
            Rule(#"ToolbarItem\(placement: \.primaryAction\) \{\s*Button\("(Restore|Move…)", systemImage"#, 2,
                 "Restore and Move: toolbar buttons (#213)"),
            Rule(#"Button \{\s*copy\(field\)\s*\} label: \{\s*rowText\(field\)\s*\}\s*(//[^\n]*\n\s*)*"#
                 + #"\.foregroundStyle\(\.primary\)"#, 1, "the value's tap: the label colour"),
            Rule(#"Button\("Delete Entry"[^\n]*\n\s*\.foregroundStyle\(place\.isSaving \? Color\.secondary : "#
                 + #"DestructiveColor\.label\(colorScheme\)\)"#, 1, "Delete Entry: the app's own red, dimmed during a save (#299)"),
            Rule(#"\.contextMenu \{\s*if field\.canCopy \{\s*Button\("Copy""#, 1, "Copy: a context-menu item"),
            Rule(#"func extraActions\(_ field: EntryDetail\.Field\) -> some View \{[\s\S]*?Button\(String\(localized: "Open "#, 1,
                 "Open: in extraActions, a swipe action and context-menu item only")
        ]),
        ("OneTimeCodeRow.swift", [
            Rule(#"Button\(action: copy\) \{[\s\S]*?\.foregroundStyle\(\.primary\)\s*\.accessibilityHint"#, 1,
                 "the code's tap: the label colour"),
            Rule(#"\.contextMenu \{\s*if case \.code = [^\n]*\n\s*Button\("Copy""#, 1, "Copy: a context-menu item")
        ]),
        ("GroupEditorView.swift", []),
        ("DatabaseOutlineView.swift", [
            Rule(#"Button\("Edit Top Group"[^\n]*\n\s*\.buttonStyle\(CardIconButtonStyle\(\)\)"#, 1,
                 "Edit Top Group, in the list's header: the card style (#213)"),
            Rule(#"func groupMenu\([\s\S]*?Button\("New Entry""#, 1, "New Entry: a context-menu item"),
            Rule(#"func groupMenu\([\s\S]*?Button\("Edit Group""#, 1, "Edit Group: a context-menu item")
        ]),
        ("GroupPickerView.swift", [
            Rule(#"label: \{\s*name\(destination\)\s*\}\s*(//[^\n]*\n\s*)*\.foregroundStyle\(model\.isSaving \? \.secondary : \.primary\)"#,
                 1, "a group's row: the label colour, dimmed during a save"),
            Rule(#"ToolbarItem\(placement: \.cancellationAction\) \{\s*Button\("Cancel"\)"#, 1, "Cancel: a toolbar button"),
            Rule(#"\) \{ refusal in\s*Button\("OK", role: \.cancel\)"#, 1, "OK: the refusal's alert"),
            Rule(#"\) \{ _ in\s*Button\("OK", role: \.cancel\)"#, 1, "OK: the notice's alert"),
            Rule(#"struct PlaceButtons: View[\s\S]*?Button\("Restore""#, 1, "Restore: a menu and swipe item only"),
            Rule(#"struct PlaceButtons: View[\s\S]*?Button\("Move…""#, 1, "Move: a menu and swipe item only"),
            Rule(#"struct PlaceButtons: View[\s\S]*?Button\("Delete", systemImage"#, 1, "Delete: a menu and swipe item only (#299)"),
            Rule(#"struct EmptyBinButton: View[\s\S]*?Button\("Empty Recycle Bin""#, 1, "Empty Recycle Bin: a menu and swipe item only"),
            Rule(#"\) \{ question in\s*Button\(role: \.destructive\)[^\n]*\n\s*Button\("Cancel", role: \.cancel\)"#, 1,
                 "Delete and Cancel: the question's alert"),
            Rule(#"Button\(role: \.destructive\) \{ places\.deleteForGood"#, 1, "Delete, counted with the line above")
        ])
    ]

    @Test("Every button of the entry and group screens is classified, and each one in a row draws the label colour")
    func screenButtonsNeutral() throws {
        let views = Self.controls.deletingLastPathComponent()
        for screen in Self.screenButtons {
            let text = try String(contentsOf: views.appending(path: screen.file), encoding: .utf8)
            let buttons = text.matches(of: try Regex(#"\bButton\s*[({]"#)).count
            #expect(buttons == screen.rules.map(\.count).reduce(0, +), "\(screen.file): a button not classified here")
            for rule in screen.rules {
                #expect(text.matches(of: try Regex(rule.pattern)).count == rule.count, "\(screen.file): \(rule.why)")
            }
        }
        // The detail's extra actions appear only as a swipe action and in the context menu, never in a row.
        let detail = try String(contentsOf: views.appending(path: "EntryDetailView.swift"), encoding: .utf8)
        #expect(detail.matches(of: try Regex(#"extraActions\(field\)"#)).count == 2)
        #expect(detail.matches(of: try Regex(#"\.swipeActions\(edge: \.leading\) \{ extraActions\(field\) \}"#)).count == 1)
        #expect(detail.matches(of: try Regex(#"\.contextMenu \{(\s|.)*?\n\s*extraActions\(field\)\n\s*\}"#)).count == 1)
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

    @Test("Deleting is written at 4.5:1: red on a card, white on a swipe's button, light and dark (#299)")
    func deleteContrast() {
        let cards: [(ColorScheme, Color)] = [(.light, .white), (.dark, Color(red: 0.11, green: 0.11, blue: 0.118))]
        for (scheme, card) in cards {
            #expect(Self.contrast(DestructiveColor.label(scheme), on: card, scheme) >= 4.5, "\(scheme)")
            #expect(Self.contrast(.white, on: SwipeTint.delete, scheme) >= 4.5, "\(scheme)")
            #expect(Self.contrast(.white, on: SwipeTint.action, scheme) >= 4.5, "\(scheme)")
        }
        #expect(Self.contrast(Color(red: 1, green: 0.22, blue: 0.235), on: .white, .light) < 4.5, "the system's red would not do")
    }

    @Test("The old yellow glyph fails the same measure (the test can see the bug)")
    func yellowFails() {
        // AccentColor light, #FFB703 (docs/DESIGN.md).
        let yellow = Color(red: 0xFF / 255, green: 0xB7 / 255, blue: 0x03 / 255)
        #expect(Self.contrast(yellow, on: EntryDetailView.filledBackground(.light), .light) < 3)
    }
}
