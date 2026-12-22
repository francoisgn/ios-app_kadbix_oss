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

    @Test("The marked preset is the one the current mode's options equal; changing an option unmarks it")
    func marked() throws {
        let model = try Self.model()
        func marked() -> [GeneratorPreset.Kind] { model.presets.filter(model.matches).map(\.id) }
        #expect(marked() == [.wpa2], "the default options, 20 characters of every group, are WPA2's")
        for preset in model.presets {
            model.apply(preset)
            #expect(marked() == [preset.id])
        }
        model.random.symbols = false
        #expect(marked().isEmpty)
        model.mode = .passphrase
        model.passphrase.wordCount = 4
        #expect(marked() == [.cccs])
        model.passphrase.separator = "."
        #expect(marked().isEmpty)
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
        let secondary = #"if source\.isSecondary \{\s*Text\("Secondary source: "#
        #expect(try GeneratorDesignTests.count(secondary, in: page) == 1, "WPA2's source is marked as secondary")
        let buttons = try GeneratorDesignTests.source("Kadbix/Views/GeneratorPresetsSection.swift")
        #expect(try GeneratorDesignTests.count(#"NavigationLink"#, in: buttons) == 1)
        let generator = try GeneratorDesignTests.source("Kadbix/Views/GeneratorView.swift")
        #expect(try GeneratorDesignTests.count(#"GeneratorPresetsSection\(model: model\)"#, in: generator) == 1)
    }
}
