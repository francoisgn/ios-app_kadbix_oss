// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// #387: the merge rules told to the user. Each has its words in every language of the app, and tests that prove it, listed in
/// docs/lots/LOT-016-merge-engine.md: whoever changes a rule finds the text to change.
@Suite("Merge rules")
struct MergeRuleTests {
    static let root = DesignSystemTests.app.deletingLastPathComponent()
    static let engineTests = root.appending(path: "Packages/KDBXKit/Tests/KDBXKitTests")

    @Test("The intro, and the title and text of every rule, are translated into every language of the catalog")
    func translated() throws {
        let strings = try LocalizationTests.load().strings
        let languages = Set(strings.values.flatMap { ($0.localizations ?? [:]).keys })
        #expect(languages.contains("fr"))
        for resource in [MergeRule.intro] + MergeRule.allCases.flatMap({ [$0.title, $0.text] }) {
            let entry = try #require(strings[resource.key], "\(resource.key)")
            for language in languages.sorted() {
                let unit = entry.localizations?[language]?.stringUnit
                #expect(unit?.state == "translated" && unit?.value.isEmpty == false, "\(language): \(resource.key)")
            }
        }
    }

    @Test("No two rules read the same")
    func distinct() {
        let words = MergeRule.allCases.flatMap { [$0.title.key, $0.text.key] }
        #expect(Set(words).count == words.count)
    }

    /// The names in the table's row of each rule: `Suite.test`.
    static func proofs() throws -> [String: [String]] {
        let spec = try String(contentsOf: root.appending(path: "docs/lots/LOT-016-merge-engine.md"), encoding: .utf8)
        let section = try #require(spec.components(separatedBy: "\n## ").first { $0.hasPrefix("Rules told to the user") })
        var proofs: [String: [String]] = [:]
        for line in section.split(separator: "\n") {
            guard let rule = line.firstMatch(of: /^\| `(\w+)` \|/) else { continue }
            proofs[String(rule.output.1)] = line.matches(of: /`(\w+\.\w+)`/).map { String($0.output.1) }
        }
        return proofs
    }

    @Test("Every rule, and nothing else, is in the table of the engine's spec, with tests that exist")
    func proven() throws {
        let proofs = try Self.proofs()
        #expect(Set(proofs.keys) == Set(MergeRule.allCases.map(\.rawValue) + ["intro"]))
        for (rule, tests) in proofs {
            var isInEngine = false
            for test in tests {
                let names = test.split(separator: ".").map(String.init)
                let files = [Self.engineTests, DesignSystemTests.app.appending(path: "KadbixTests")]
                    .map { $0.appending(path: names[0] + ".swift") }
                let file = try #require(files.first { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }, "\(test)")
                isInEngine = isInEngine || file == files[0]
                let text = try String(contentsOf: file, encoding: .utf8)
                // The attribute right above it, on at most four lines: a helper proves nothing.
                let pattern = #"@Test\([^\n]*\n(?:[^\n]*\n){0,3}? *func "# + names[1] + #"\("#
                #expect(try DesignSystemTests.count(pattern, in: text) == 1, "\(rule): \(test)")
            }
            // What the app decides beside the engine: what a lock does, which key the merge is saved with, and when it asks.
            #expect(isInEngine || ["intro", "newKey", "automatic"].contains(rule) && !tests.isEmpty, "\(rule)")
        }
    }

    @Test("Settings and the merge screen open the rules; the page shows them all")
    func linked() throws {
        func source(_ name: String) throws -> String {
            try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/\(name).swift"), encoding: .utf8)
        }
        for screen in ["SettingsView", "MergeView"] {
            let link = #"NavigationLink\("Merge Rules"\) \{\s*MergeRulesView\(\)"#
            #expect(try DesignSystemTests.count(link, in: source(screen)) == 1, "\(screen)")
        }
        // On the merge's sheet, a swipe under the page would lose what was chosen: the page has the guard too.
        let guarded = #"MergeRulesView\(\)\s*(?://[^\n]*\s*)*\.interactiveDismissDisabled\(!flow\.canSwipeAway\)"#
        #expect(try DesignSystemTests.count(guarded, in: source("MergeView")) == 1)
        #expect(try DesignSystemTests.count(#"ForEach\(MergeRule\.allCases\)"#, in: source("MergeRulesView")) == 1)
        #expect(try LocalizationTests.load().strings["Merge Rules"] != nil)
    }
}
