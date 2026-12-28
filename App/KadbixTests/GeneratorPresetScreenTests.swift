// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// The generator's preset buttons and the Recommendations page (#136): a button sets the preset's options, the page
/// lists every preset with its quotes, name and link. The figures are checked in KDBXKit (`GeneratorPresetTests`).
@MainActor
@Suite("Generator presets on screen")
struct GeneratorPresetScreenTests {
    static func model() throws -> GeneratorModel { GeneratorModel(defaults: try GeneratorModelTests.defaults()) }

    @Test("A preset replaces the options, whatever they were, makes a new value and is remembered", arguments: GeneratorPreset.all)
    func apply(preset: GeneratorPreset) throws {
        let defaults = try GeneratorModelTests.defaults()
        let model = GeneratorModel(defaults: defaults)
        model.random = RandomPasswordOptions(length: 40, digits: true, excludeLookAlikes: true)
        let passphrase = PassphraseOptions(wordCount: 9, separator: ".", capitalize: true, includeDigit: true)
        model.passphrase = passphrase
        let before = model.generated.value
        model.apply(preset)
        #expect(model.mode == .random, "the kind of secret stays the user's choice")
        #expect(model.random == preset.random)
        #expect(model.passphrase == preset.passphrase ?? passphrase, "no word count in the quotes: left alone")
        #expect(model.generated.value != before)
        #expect(model.generated.value.count == preset.random.length)
        let again = GeneratorModel(defaults: defaults)
        #expect(again.random == model.random)
        #expect(again.passphrase == model.passphrase)
    }

    @Test("In Passphrase mode a preset makes a passphrase of its word count")
    func applyPassphrase() throws {
        let model = try Self.model()
        model.mode = .passphrase
        for preset in model.presets {
            model.apply(preset)
            #expect(model.mode == .passphrase)
            let options = try #require(preset.passphrase)
            #expect(model.passphrase == options)
            #expect(model.generated.entropyBits == options.entropyBits(listSize: 7_776))
        }
    }

    @Test("ANSSI first in Password mode; in Passphrase mode only the sources that give a word count")
    func offered() throws {
        let model = try Self.model()
        #expect(model.presets.map(\.id) == [.anssi, .nist, .cccs, .windowsLAPS, .wpa2])
        model.mode = .passphrase
        #expect(model.presets.map(\.id) == [.cccs, .windowsLAPS])
    }

    static func marked(_ model: GeneratorModel) -> [GeneratorPreset.Kind] {
        model.presets.filter(model.isMarked).map(\.id)
    }

    @Test("A first opening marks nothing, though the default password options equal ANSSI's (review of #294, N1)")
    func nothingMarkedAtFirst() throws {
        let model = try Self.model()
        #expect(model.random == GeneratorPreset.all.first?.random, "ANSSI's options, without a tap on it")
        #expect(Self.marked(model).isEmpty)
        model.mode = .passphrase
        #expect(Self.marked(model).isEmpty)
        // LAPS's 6 words were the default until #170: reached by hand, they mark nothing either.
        model.passphrase.wordCount = 6
        #expect(model.passphrase == GeneratorPreset.all.first { $0.id == .windowsLAPS }?.passphrase)
        #expect(Self.marked(model).isEmpty)
        // Options that come to equal a preset without a tap on it.
        model.passphrase.wordCount = 4
        #expect(Self.marked(model).isEmpty)
    }

    @Test("The mark is the last preset tapped, while the current mode's options equal it")
    func marked() throws {
        let model = try Self.model()
        for preset in model.presets {
            model.apply(preset)
            #expect(Self.marked(model) == [preset.id])
        }
        model.random.symbols = false
        #expect(Self.marked(model).isEmpty)
        let cccs = try #require(GeneratorPreset.all.first { $0.id == .cccs })
        model.apply(cccs)
        model.mode = .passphrase
        #expect(Self.marked(model) == [.cccs], "the tap set the passphrase options too (#136)")
        model.passphrase.separator = "."
        #expect(Self.marked(model).isEmpty)
    }

    @Test("A new opening marks nothing, even when the remembered options come from a tap")
    func markNotRemembered() throws {
        let defaults = try GeneratorModelTests.defaults()
        let model = GeneratorModel(defaults: defaults)
        let anssi = try #require(GeneratorPreset.all.first)
        model.apply(anssi)
        #expect(Self.marked(model) == [.anssi])
        let again = GeneratorModel(defaults: defaults)
        #expect(again.random == anssi.random)
        #expect(Self.marked(again).isEmpty)
    }

    @Test("VoiceOver hears the source and what the button sets; the marked one is selected (N7)")
    func spokenButton() throws {
        let model = try Self.model()
        for preset in model.presets {
            #expect(model.spokenLabel(of: preset) == "\(String(localized: preset.name)), \(model.detail(of: preset))")
            // The name starts with what the button shows, so that Voice Control finds it.
            #expect(String(localized: preset.name).hasPrefix(preset.shortName + " ("), "\(preset.id)")
        }
        let view = try GeneratorDesignTests.source("Kadbix/Views/GeneratorPresetsSection.swift")
        for modifier in [#"let isMarked = model\.isMarked\(preset\)"#,
                         #"\.accessibilityLabel\(Text\(verbatim: model\.spokenLabel\(of: preset\)\)\)"#,
                         #"\.accessibilityAddTraits\(isMarked \? \.isSelected : \[\]\)"#,
                         #"Image\(systemName: KadbixSymbol\.chosenPreset\.name\)\s*\.opacity\(isMarked \? 1 : 0\)"#] {
            #expect(try GeneratorDesignTests.count(modifier, in: view) == 1, "\(modifier)")
        }
        let others = KadbixSymbol.allCases.filter { $0 != .chosenPreset }.map(\.name)
        #expect(!others.contains(KadbixSymbol.chosenPreset.name), "its own symbol: neither copied nor available")
    }

    @Test("A button says what it sets in the current mode")
    func detail() throws {
        let model = try Self.model()
        let cccs = try #require(GeneratorPreset.all.first { $0.id == .cccs })
        #expect(model.detail(of: cccs) == String(localized: "\(12.formatted()) characters"))
        model.mode = .passphrase
        #expect(model.detail(of: cccs) == String(localized: "\(4.formatted()) words"))
    }

    @Test("The Recommendations page has a name, a summary, a link and dates for every preset", arguments: GeneratorPreset.all)
    func page(preset: GeneratorPreset) throws {
        #expect(!String(localized: preset.name).isEmpty)
        #expect(!String(localized: preset.summary).isEmpty)
        #expect(preset.source.link?.scheme == "https")
        // Dates read as days, whatever the device's time zone.
        let day = try #require(GeneratorPreset.day(preset.source.updated))
        #expect(day.contains(String(preset.source.updated.prefix(4))), "\(day)")
        #expect(GeneratorPreset.day("soon") == nil)
        let month = try #require(GeneratorPreset.day("2005-05"))
        #expect(month.contains("2005") && !month.contains("1"), "a month has no day: \(month)")
        // Where the four groups are not in the source's text, the summary says whose choice they are (N4).
        if [.anssi, .nist, .wpa2].contains(preset.id) {
            #expect(preset.summary.key.lowercased().contains("the four groups are kadbix’s choice"), "\(preset.id)")
        }
        // The names and summaries ship in French too.
        let keys = try LocalizationTests.load().strings.keys
        #expect(keys.contains(preset.name.key), "\(preset.name.key)")
        #expect(keys.contains(preset.summary.key), "\(preset.summary.key)")
    }

    @Test("The page lists the presets of the engine, says no source endorses Kadbix, and opens from the generator")
    func pageSource() throws {
        let page = try GeneratorDesignTests.source("Kadbix/Views/RecommendationsView.swift")
        #expect(try GeneratorDesignTests.count(#"ForEach\(GeneratorPreset\.all\)"#, in: page) == 1)
        #expect(try GeneratorDesignTests.count("None of these organizations has reviewed or endorsed Kadbix", in: page) == 1)
        #expect(try GeneratorDesignTests.count("The strength levels are Kadbix’s own", in: page) == 1, "not ANSSI's scale")
        let secondary = #"if source\.isSecondary \{\s*Text\("Secondary source: "#
        #expect(try GeneratorDesignTests.count(secondary, in: page) == 1, "WPA2's source is marked as secondary")
        let buttons = try GeneratorDesignTests.source("Kadbix/Views/GeneratorPresetsSection.swift")
        #expect(try GeneratorDesignTests.count(#"NavigationLink"#, in: buttons) == 1)
        let link = #"NavigationLink\s*\{\s*RecommendationsView\(\)\s*\}\s*label:"#
        #expect(try GeneratorDesignTests.count(link, in: buttons) == 1, "to the Recommendations page")
        let generator = try GeneratorDesignTests.source("Kadbix/Views/GeneratorView.swift")
        #expect(try GeneratorDesignTests.count(#"GeneratorPresetsSection\(model: model\)"#, in: generator) == 1)
    }
}
