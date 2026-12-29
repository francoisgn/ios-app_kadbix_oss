// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
@testable import Kadbix

/// The design system's rules (docs/DESIGN.md, ADR 0006): one source for the app's symbols, which all exist on the
/// platform; one prominent action per screen, only through the design system; the app ships its icon in its three
/// appearances.
@Suite("Design system")
struct DesignSystemTests {
    /// `App/`, read in place (simulator tests run on the host, like the fixtures).
    static let app = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    /// Every Swift file of every target folder under `App/` (the app, its extensions, any added later), at any depth,
    /// except the tests, the project, the shared settings and the design system itself.
    static func sources() throws -> [(name: String, text: String)] {
        let skipped: Set<String> = ["KadbixTests", "Config"]
        let roots = try FileManager.default.contentsOfDirectory(at: app, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .filter { !skipped.contains($0.lastPathComponent) && $0.pathExtension != "xcodeproj" }
        var files: [URL] = []
        for root in roots {
            let walker = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            for case let url as URL in walker where url.pathExtension == "swift"
                && !url.pathComponents.contains("DesignSystem") {
                files.append(url)
            }
        }
        return try files.map { ($0.path(percentEncoded: false), try String(contentsOf: $0, encoding: .utf8)) }
    }

    /// Matches of `pattern`, with `\b` at every letter/non-letter edge: Swift's default (Unicode) boundary sees no
    /// edge in `x.navigationBarItems` or `Button.init` (#223 review).
    static func count(_ pattern: String, in text: String) throws -> Int {
        text.matches(of: try Regex(pattern).wordBoundaryKind(.simple)).count
    }

    @Test("The logo of the app-switcher cover and the empty My Vaults screen ships in the app (#111, #116)")
    func logoAsset() {
        #if canImport(UIKit)
        #expect(UIImage(named: KadbixLogo.asset) != nil)
        #elseif canImport(AppKit)
        #expect(NSImage(named: KadbixLogo.asset) != nil)
        #endif
    }

    @Test("The app-switcher cover and the empty My Vaults screen show the app's logo, not a symbol (#111, #116)")
    func logoScreens() throws {
        for screen in ["Kadbix/Views/PrivacyCoverView.swift", "Kadbix/Views/MyVaultsView.swift"] {
            let text = try String(contentsOf: Self.app.appending(path: screen), encoding: .utf8)
            #expect(try Self.count(#"KadbixLogo\("#, in: text) == 1, "\(screen)")
        }
    }

    @Test("My Vaults keeps its toolbar buttons visible: no secondary placement, so no \"…\" overflow (#131, #193)")
    func myVaultsToolbarVisible() throws {
        let text = try String(contentsOf: Self.app.appending(path: "Kadbix/Views/MyVaultsView.swift"), encoding: .utf8)
        #expect(try Self.count(#"\.secondaryAction"#, in: text) == 0)
        // One group in the primary placement holds the four (owner F9, #131; Settings, #198), each at the system size
        // (#222), and no other placement that could push one into a menu.
        #expect(try Self.count(#"ToolbarItemGroup\(placement: \.primaryAction\)"#, in: text) == 1)
        #expect(try Self.count(#"ToolbarItem\(placement:"#, in: text) == 0)
        let item = #"(Button|Menu)\("(Sort|Open Vault|Generator|Settings)", systemImage: KadbixSymbol\."#
            + #"(sort|openVault|generator|settings)\.name"#
        #expect(try Self.count(item, in: text) == 4)
    }

    /// A source as code only: line ends made `\n`, comments removed, every string literal emptied to `""`, in one
    /// left-to-right pass, so a brace, a `//` or a modifier name inside a string never counts (#223 review).
    static func code(_ text: String) throws -> String {
        let lines = text.replacing("\r\n", with: "\n").replacing("\r", with: "\n")
        let token = try Regex(#""{3}[\s\S]*?"{3}|"(?:\\.|[^"\\\n])*"|//[^\n]*|/\*[\s\S]*?\*/"#)
        return lines.replacing(token) { $0.output[0].substring?.first == "/" ? "" : #""""# }
    }

    /// Every `.toolbar { … }` of a source's code: its body, braces matched, and what follows its closing brace.
    static func toolbars(in code: String) throws -> [(body: Substring, after: Substring)] {
        try code.matches(of: Regex(#"\.toolbar\s*\{"#)).map { match in
            var depth = 1
            var end = match.range.upperBound
            while depth > 0, end < code.endIndex {
                if code[end] == "{" { depth += 1 } else if code[end] == "}" { depth -= 1 }
                end = code.index(after: end)
            }
            return (code[match.range.upperBound..<end], code[end...])
        }
    }

    @Test("Every toolbar symbol takes the system's default size: a titled button, no size override (owner, #222)")
    func toolbarSymbolsSystemSize() throws {
        // Owner decision ui.toolbar_symbol_size (docs/DECISIONS.md), reversing F9's "plus gros" (#131): one size on every
        // screen, the bar's own. Toolbars are only written `.toolbar { … }`, so the scan reads them all; inside, only the
        // listed types (a new one is a reviewed change here), every control built from its title (no custom label,
        // where a size could hide: ToolbarIcon, #141), and no modifier that sizes, on an item or on the toolbar.
        let otherForms = #"\.toolbar\s*\(\s*(content|id)\s*:|\bToolbarContent(Builder)?\b|\bnavigationBarItems\b"#
        let size = #"\.(font|fontWeight|bold|imageScale|controlSize|dynamicTypeSize|scaleEffect|frame|resizable"#
            + #"|environment|buttonStyle|labelStyle|menuStyle)\s*\("#
        let untitled = #"\b(Button|Menu|Toggle|Picker)\b(?!\s*\(\s*")"#
        // Controls and their menu rows, plus the model types the actions build (My Vaults: the generator sheet).
        // The progress of a save takes the place of its button (ui.save_button, #254): the system's own indicator.
        let allowed: Set = ["ToolbarItem", "ToolbarItemGroup", "Button", "Menu", "Toggle", "Picker", "Text", "Binding",
                            "GeneratorModel", "ProgressView"]
        let typeUse = try Regex(#"\b([A-Z]\w*)\s*(?:\.init\s*)?[({]"#).wordBoundaryKind(.simple)
        var seen: [String] = []
        for (name, text) in try Self.sources() {
            let code = try Self.code(text)
            #expect(try Self.count(otherForms, in: code) == 0, "\(name): a toolbar the scan does not read")
            for toolbar in try Self.toolbars(in: code) {
                seen.append(name)
                let body = String(toolbar.body)
                #expect(try Self.count(size, in: body) == 0, "\(name): a size modifier in a toolbar")
                #expect(try Self.count(untitled, in: body) == 0, "\(name): a control without its title in a toolbar")
                let types = Set(body.matches(of: typeUse).compactMap { $0.output[1].substring.map(String.init) })
                #expect(types.isSubset(of: allowed), "\(name): \(types.subtracting(allowed).sorted()) in a toolbar")
                #expect(try toolbar.after.prefixMatch(of: Regex(#"\s*"# + size)) == nil, "\(name): a size on the toolbar")
            }
        }
        for screen in ["Views/MyVaultsView.swift", "Views/RootView.swift", "Views/GeneratorView.swift"] {
            #expect(seen.contains { $0.hasSuffix(screen) }, "the scan reads the toolbar of \(screen)")
        }
    }

    @Test("The open vault: Save, only with unsaved changes, between New Entry and Lock, a progress named for VoiceOver while saving (#254)")
    func vaultSaveButton() throws {
        let text = try String(contentsOf: Self.app.appending(path: "Kadbix/Views/RootView.swift"), encoding: .utf8)
        let save = #"if model\.hasUnsavedChanges \{\s*ToolbarItem\(placement: \.primaryAction\) \{\s*if model\.isSaving \{\s*"#
            + #"ProgressView\(\)\.accessibilityLabel\(Text\("Saving…"\)\)\s*\} else \{\s*"#
            + #"Button\("Save", action: session\.startSave\)"#
        #expect(try Self.count(save, in: text) == 1)
        #expect(try Self.count(#"Button\("Save""#, in: text) == 1)
        let places = [#"Button("New Entry","#, #"Button("Save","#, #"Button("Lock","#].compactMap { text.range(of: $0)?.lowerBound }
        #expect(places.count == 3 && places == places.sorted())
        // No placement that could push one into a "…" menu (#193).
        #expect(try Self.count(#"\.secondaryAction"#, in: text) == 0)
    }

    @Test("While saving: Lock is off, Stop is off once the replace starts; Save answers to ⌘S")
    func whileSaving() throws {
        let root = try String(contentsOf: Self.app.appending(path: "Kadbix/Views/RootView.swift"), encoding: .utf8)
        let lock = #"Button\("Lock", systemImage: KadbixSymbol\.lock\.name, action: session\.requestLock\)"#
            + #"[\s\S]*?\.disabled\(model\.isSaving\)\s*\}"#
        #expect(try Self.count(lock, in: root) == 1)
        // An alert, not a confirmation dialog: with this much text at the largest size, the dialog's popover made UIKit lay it
        // out for ever, and the app crashed with the unsaved changes (iOS 27.3). And the dialog hides "Keep Editing".
        #expect(try Self.count(#"\.alert\(Text\("Lock and discard your unsaved changes\?"\)"#, in: root) == 1)
        #expect(try Self.count(#"confirmationDialog"#, in: root) == 0)
        #expect(try Self.count(#"Button\("Save", action: session\.startSave\)\.keyboardShortcut\("s"\)"#, in: root) == 1)
        let section = try String(contentsOf: Self.app.appending(path: "Kadbix/Views/UnsavedChangesSection.swift"), encoding: .utf8)
        #expect(try Self.count(#"Button\("Stop Saving", action: changes\.stop\)\.disabled\(!changes\.canStop\)"#, in: section) == 1)
        // The lock's save, from the unlock screen (#254).
        let unlock = try String(contentsOf: Self.app.appending(path: "Kadbix/Views/UnlockView.swift"), encoding: .utf8)
        let stop = #"Button\("Stop Saving", action: model\.stopSaving\)[^}]*?\.disabled\(!model\.canStopSaving\)"#
        #expect(try Self.count(stop, in: unlock) == 1)
        // There a stop loses the changes: offered only after the time in which a storage service is said not to answer.
        #expect(try Self.count(#"\.takesLong\(save == \.saving, after: VaultProbe\.timeout, \$takesLong\)"#, in: unlock) == 1)
    }

    @Test("My Vaults opens Settings from a gear among its toolbar buttons, read \"Settings\" by VoiceOver (#198, #222)")
    func myVaultsSettingsButton() throws {
        let text = try String(contentsOf: Self.app.appending(path: "Kadbix/Views/MyVaultsView.swift"), encoding: .utf8)
        // A titled system button (ui.toolbar_symbol_size, #222): the title is what VoiceOver reads.
        let gear = #"Button\("Settings", systemImage: KadbixSymbol\.settings\.name\) \{ showsSettings = true \}"#
        #expect(try Self.count(gear, in: text) == 1)
        #expect(try Self.count(#"SettingsView\(version: \.current\)"#, in: text) == 1)
        #expect(KadbixSymbol.settings.name == "gearshape")
    }

    @Test("Settings › About: the version is selectable, Debug builds are marked with their commit, the word list is credited (#198, #200)")
    func settingsAbout() throws {
        let text = try String(contentsOf: Self.app.appending(path: "Kadbix/Views/SettingsView.swift"), encoding: .utf8)
        #expect(try Self.count(#"Text\(version\.summary\)\s*\.textSelection\(\.enabled\)"#, in: text) == 1)
        // The development mark, with the commit (#200), selectable too.
        let development = #"if version\.isDevelopmentBuild \{\s*(?://[^\n]*\s*)*Text\(version\.developmentLabel\)"#
            + #"\s*\.foregroundStyle\(\.secondary\)\s*\.textSelection\(\.enabled\)"#
        #expect(try Self.count(development, in: text) == 1)
        #expect(try Self.count(#"Text\("Words from the EFF large word list \(eff\.org, CC BY 4\.0\)\."\)"#, in: text) == 1)
    }

    @Test("Settings: inline reveal choices that wrap, under the section header, check in the controls' tint (#167)")
    func settingsRevealInline() throws {
        // Mac check of #199 at AX5 on an iPhone SE: the menu-style value truncated ("Sho…onds"). Inline rows wrap. The
        // header shows the title; the picker's own label is hidden so it is not shown twice. The check mark, the only
        // sign of the chosen mode, takes the controls' tint, not the brand yellow (unreadable on a white row).
        let text = try String(contentsOf: Self.app.appending(path: "Kadbix/Views/SettingsView.swift"), encoding: .utf8)
        let inline = #"Picker\("Reveal Hidden Values", selection: \$revealMode\) \{[^}]*\}\s*"#
            + #"\.pickerStyle\(\.inline\)\s*\.labelsHidden\(\)\s*\.kadbixControlTint\(\)"#
        #expect(try Self.count(inline, in: text) == 1)
        #expect(try Self.count(#"\} header: \{\s*Text\("Reveal Hidden Values"\)\s*\} footer: \{"#, in: text) == 1)
        #expect(try Self.count(#"\.pickerStyle\("#, in: text) == 1, "no other style on the picker")
    }

    @Test("My Vaults: modified, opened and size are the smallest text of a row (#144), every line of them uses it")
    @MainActor func vaultMetadataSmall() throws {
        #expect(VaultRow.metadataFont == .caption2)
        let text = try String(contentsOf: Self.app.appending(path: "Kadbix/Views/MyVaultsView.swift"), encoding: .utf8)
        // Each line pinned on its own: the modified/size group (the `ViewThatFits`) and the opened line.
        let group = #"ViewThatFits\(in: \.horizontal\) \{(?:\n[^\n]*){1,6}?\n\s*\}\n\s*\.font\(Self\.metadataFont\)"#
        #expect(try Self.count(group, in: text) == 1, "the modified/size group")
        #expect(try Self.count(#"Text\("Opened [^\n]*\n\s*\.font\(Self\.metadataFont\)"#, in: text) == 1, "the opened line")
    }

    @Test("Every symbol of the app exists on this platform", arguments: KadbixSymbol.allCases)
    func symbolResolves(symbol: KadbixSymbol) {
        #if canImport(UIKit)
        #expect(UIImage(systemName: symbol.name) != nil, "\(symbol.name)")
        #elseif canImport(AppKit)
        #expect(NSImage(systemSymbolName: symbol.name, accessibilityDescription: nil) != nil, "\(symbol.name)")
        #endif
    }

    @Test("The scan sees the app's screens, its entry point and the AutoFill extension")
    func scanCoverage() throws {
        let names = try Self.sources().map(\.name)
        for expected in ["Views/RootView.swift", "Views/UnlockView.swift", "KadbixApp.swift",
                         "AutoFill/CredentialProviderViewController.swift"] {
            #expect(names.contains { $0.hasSuffix(expected) }, "\(expected)")
        }
    }

    @Test("No tap target that only responds where it draws: no plain or borderless button style, no onTapGesture (#109)")
    func noPartialTapTargets() throws {
        // A plain or borderless button, or a tap gesture, responds only on what its content draws: in a list the empty
        // space and the margins of a row stay dead (#109). Rows use the default style, which the List makes whole.
        let partial = #"buttonStyle\(\s*\.(plain|borderless)|PlainButtonStyle\(|BorderlessButtonStyle\(|\.onTapGesture"#
        for (name, text) in try Self.sources() {
            let code = text.replacing(try Regex(#"/\*[\s\S]*?\*/"#), with: "").replacing(try Regex(#"//[^\n]*"#), with: "")
            #expect(try Self.count(partial, in: code) == 0, "\(name)")
        }
    }

    @Test("Every symbol argument (systemImage:, systemName:, systemSymbolName:) is a KadbixSymbol, nothing else")
    func noLiteralSymbols() throws {
        // Positive rule: a literal, a raw string, a comment before it or a local constant all fail it.
        for (name, text) in try Self.sources() {
            #expect(try Self.count(#"system(Image|Name|SymbolName)\s*:(?!\s*KadbixSymbol\.)"#, in: text) == 0, "\(name)")
        }
    }

    @Test("No prominent style outside the design system; at most one kadbixPrimaryAction() per file")
    func onePrimaryAction() throws {
        for (name, text) in try Self.sources() {
            #expect(try Self.count(#"[Pp]rominent"#, in: text) == 0, "\(name)")
            #expect(try Self.count(#"kadbixPrimaryAction\s*\("#, in: text) <= 1, "\(name)")
        }
    }

    @Test("The primary action keeps a black label on the yellow tint (brand.colors)")
    func primaryActionLabel() throws {
        let source = try String(contentsOf: Self.app.appending(path: "Kadbix/DesignSystem/PrimaryAction.swift"), encoding: .utf8)
        #expect(source.contains(".foregroundStyle(.black)"))
    }

    @Test("The app bundle carries AppIcon")
    func appIcon() throws {
        let icons = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
        let primary = try #require(icons["CFBundlePrimaryIcon"] as? [String: Any])
        #expect(primary["CFBundleIconName"] as? String == "AppIcon")
    }

    @Test("AppIcon has its three appearances (any, dark, tinted), each with its image")
    func appIconAppearances() throws {
        let folder = Self.app.appending(path: "Kadbix/Assets.xcassets/AppIcon.appiconset")
        let catalog = try JSONDecoder().decode(AssetCatalog.self, from: Data(contentsOf: folder.appending(path: "Contents.json")))
        let kinds = catalog.images.map { image in
            image.appearances?.first { $0.appearance == "luminosity" }?.value ?? "any"
        }
        #expect(kinds.sorted() == ["any", "dark", "tinted"])
        #expect(Set(catalog.images.compactMap(\.filename)).count == 3, "one image per appearance")
        for image in catalog.images {
            let file = try #require(image.filename)
            #expect(FileManager.default.fileExists(atPath: folder.appending(path: file).path(percentEncoded: false)), "\(file)")
        }
    }
}

/// `Contents.json` of an asset-catalog image set, the fields the icon test reads.
private struct AssetCatalog: Decodable {
    let images: [AssetCatalogImage]
}

private struct AssetCatalogImage: Decodable {
    let filename: String?
    let appearances: [AssetCatalogAppearance]?
}

private struct AssetCatalogAppearance: Decodable {
    let appearance: String
    let value: String
}
