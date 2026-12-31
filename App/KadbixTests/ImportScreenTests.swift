// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import SwiftUI
import Testing
#if os(iOS)
import UIKit
#endif
@testable import Kadbix

/// #252: the Import button in the open vault's bar, and what is said of an import, in English and French.
@MainActor
@Suite("Import: button and words", .timeLimit(.minutes(1)))
struct ImportScreenTests {
    @Test("Import sits between New Entry and Save, before Lock, in the primary group, a titled system button")
    func button() throws {
        let text = try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/RootView.swift"), encoding: .utf8)
        let item = #"ToolbarItem\(placement: \.primaryAction\) \{\s*(?://[^\n]*\s*)*"#
            + #"Button\("Import", systemImage: KadbixSymbol\.importEntries\.name, action: session\.imports\.start\)\s*"#
            + #"\.disabled\(session\.imports\.unavailable != nil\)\s*"#
            + #"\.accessibilityLabel\(Text\(ImportMessage\.button\(session\.imports\.unavailable\)\)\)"#
        #expect(try DesignSystemTests.count(item, in: text) == 1)
        let places = [#"Button("New Entry","#, #"Button("Import","#, #"Button("Save","#, #"Button("Lock","#]
            .compactMap { text.range(of: $0)?.lowerBound }
        #expect(places.count == 4 && places == places.sorted())
        #expect(KadbixSymbol.importEntries.name == "square.and.arrow.down")
    }

    @Test("Import leaves the bar only when Save shows and there is no room: Save and Lock never go into a menu for it")
    func room() {
        for width in [320.0, 375, 402, 744] {
            for large in [true, false] {
                #expect(ImportButtonRoom.hasRoom(width: width, isLargeText: large, showsSave: false))
            }
        }
        #expect(!ImportButtonRoom.hasRoom(width: 320, isLargeText: false, showsSave: true))
        #expect(ImportButtonRoom.hasRoom(width: 375, isLargeText: false, showsSave: true))
        #expect(!ImportButtonRoom.hasRoom(width: 375, isLargeText: true, showsSave: true))
        #expect(ImportButtonRoom.hasRoom(width: 744, isLargeText: true, showsSave: true))
    }

    @Test("The picker takes KDBX files only: the formats whose import is merged")
    func types() throws {
        #expect(ImportModel.fileTypes.count == 1)
        let type = try #require(ImportModel.fileTypes.first)
        #expect(type.tags[.filenameExtension]?.contains("kdbx") == true)
        #expect(type != .data)
        let session = try VaultSessionTests.session(VaultsModelTests.Sandbox())
        #expect(session.pickedFileTypes == [.item], "a vault or a key file")
        session.imports.isPicking = true
        #expect(session.isPickingFile && session.pickedFileTypes == ImportModel.fileTypes)
        session.isPickingFile = false
        #expect(!session.imports.isPicking && session.pickedFileTypes == ImportModel.fileTypes, "the answer comes after")
        session.openNew()
        #expect(session.isPickingFile && session.pickedFileTypes == [.item])
    }

    @Test("One file picker over the vault, RootView's: on iOS 26.5 a second one below it never shows")
    func onePicker() throws {
        var owners: [String] = []
        for (name, text) in try DesignSystemTests.sources() where try DesignSystemTests.count(#"\.fileImporter\("#, in: text) > 0 {
            owners.append(URL(filePath: name).lastPathComponent)
        }
        // The sheets of the import, of the merge and of a new vault (LOT-043) have one each, in a presentation of its own.
        #expect(owners.sorted() == ["CreateVaultView.swift", "ImportSourceForm.swift", "MergeKeyForm.swift", "RootView.swift"])
    }

    @Test("The sheet of a new vault: its two file dialogs side by side, neither one below the other (#252, #391)")
    func creationDialogs() throws {
        let text = try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/CreateVaultView.swift"), encoding: .utf8)
        for dialog in ["fileImporter", "fileMover"] {
            #expect(try DesignSystemTests.count(#"\.\#(dialog)\("#, in: text) == 1, "\(dialog)")
            #expect(try DesignSystemTests.count(#"Color\.clear\s*\.\#(dialog)\("#, in: text) == 1, "\(dialog)")
        }
        #expect(try DesignSystemTests.count(#"\.background \{ fileDialogs \}"#, in: text) == 1)
    }

    @Test("The end has its own Done in the form: on the iPhone Duo the sheet's bar is gone there")
    func wayOut() throws {
        let text = try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/ImportView.swift"), encoding: .utf8)
        #expect(try DesignSystemTests.count(#"Button\(action: flow\.dismiss\) \{ Text\("Done"\)"#, in: text) == 1)
    }

    @Test("The chosen destination has a check mark in the controls' tint, not an inline picker's, which stays yellow on white")
    func destinationRows() throws {
        let text = try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/ImportPreviewForm.swift"), encoding: .utf8)
        #expect(try DesignSystemTests.count(#"KadbixSymbol\.chosen\.name\)[^\n]*\.foregroundStyle\(ControlTint\.color\)"#, in: text) == 1)
        #expect(try DesignSystemTests.count(#"accessibilityAddTraits\(flow\.place == place \? \.isSelected"#, in: text) == 1)
        #expect(try DesignSystemTests.count(#"\bPicker\("#, in: text) == 0)
    }

    static let failures: [ImportFlow.Failure] = [
        .save(.write(.conflict(found: ImportSaveTests.other))), .save(.write(.access(.notFound))), .save(.write(.access(.unavailable))),
        .save(.timeUp), .stopped, .refused
    ]

    static var endings: [ImportFlow.Ending] {
        let report = ImportReport(imported: 1, group: "g", missing: ["t"], removalUnsaved: true, retryFailure: .stopped)
        return [.imported(report), .differing(report), .unchecked(report)] + failures.map { .notImported($0) }
    }

    @Test("Everything said of an import is translated, and a save that did not land says that the vault is as before")
    func translated() throws {
        var said = Self.endings.flatMap { [ImportMessage.title($0)] + ImportMessage.text($0, canRetry: true) }
        said += Self.endings.flatMap { ImportMessage.text($0, canRetry: false) }
        said += ImportFlow.Place.allCases.flatMap { [ImportMessage.place($0), ImportMessage.explanation($0)] }
        said += [ImportFlow.Stage.importing, .saving, .checking].map(ImportMessage.stage)
        said += ImportModel.Unavailable.allCases.map { ImportMessage.button($0) } + [ImportMessage.button(nil)]
        for resource in said { #expect(try SaveMessageTests.french(resource) != "MISSING", "\(resource.key)") }
        for failure in Self.failures {
            let keys = ImportMessage.text(.notImported(failure), canRetry: false).map(\.key)
            #expect(keys.contains("This vault is as it was before the import, and the file you chose was not changed."))
        }
        #expect(try SaveMessageTests.french(ImportMessage.button(nil)) == "Importer")
        #expect(Set(ImportModel.Unavailable.allCases.map { ImportMessage.button($0).key }).count == 3)
    }

    #if os(iOS)
    /// By its title: UIKit's item does not carry SwiftUI's accessibility label (the UI test of the PR read it).
    static func item(_ screen: VaultBackScreenTests.Screen, named name: String) -> UIBarButtonItem? {
        screen.navigation?.topViewController?.navigationItem.trailingItemGroups.flatMap(\.barButtonItems)
            .first { $0.title == name }
    }

    @Test("On screen: on in an open vault, off during a save")
    func onScreen() async throws {
        let setup = try await ImportSaveTests.Setup()
        let screen = try VaultBackScreenTests.Screen(setup.session)
        defer { screen.close() }
        let name = String(localized: "Import")
        #expect(try await VaultBackScreenTests.reaches { Self.item(screen, named: name)?.isEnabled == true })
        try SaveStateTests.edit(setup.unlock, "Edited")
        let save = Task { await setup.session.save() }
        await setup.held.started()
        #expect(try await VaultBackScreenTests.reaches { Self.item(screen, named: name)?.isEnabled == false })
        setup.held.end(.success(SaveStateTests.landed))
        _ = await save.value
        #expect(try await VaultBackScreenTests.reaches { Self.item(screen, named: name)?.isEnabled == true })
    }

    @Test("The import is a sheet over the vault; a lock takes it away")
    func sheet() async throws {
        let setup = try await ImportSaveTests.Setup()
        let screen = try VaultBackScreenTests.Screen(setup.session)
        defer { screen.close() }
        #expect(try await VaultBackScreenTests.reaches { screen.depth == 2 })
        _ = try await setup.preview()
        #expect(try await VaultBackScreenTests.reaches { screen.host.presentedViewController != nil })
        setup.session.deviceLocked()
        #expect(try await VaultBackScreenTests.reaches { screen.host.presentedViewController == nil })
    }
    #endif
}
