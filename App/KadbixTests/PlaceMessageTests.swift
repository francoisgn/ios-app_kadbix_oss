// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import SwiftUI
import Testing
#if canImport(UIKit)
import UIKit
#endif
@testable import Kadbix

/// #213: what is said of a restore and a move, in English and French, with names as they are written.
@MainActor
@Suite("Restore and move: messages", .timeLimit(.minutes(2)))
struct PlaceMessageTests {
    static let fallbacks: [DestinationProblem?] = [nil, .missing, .inRecycleBin, .repeatedUUID]

    @Test("Every refusal has its own words, translated", arguments: PlaceRefusal.allCases)
    func refusals(refusal: PlaceRefusal) throws {
        let reason = PlaceMessage.reason(refusal)
        #expect(try SaveMessageTests.french(reason) != "MISSING", "\(reason.key)")
        let others = PlaceRefusal.allCases.filter { $0 != refusal }.map { PlaceMessage.reason($0).key }
        #expect(!others.contains(reason.key))
    }

    @Test("Titles, places and captions are translated, with as many names as in English")
    func translated() throws {
        let restored = Self.fallbacks.map { PlaceNotice.restored(name: "a", group: "b", fallback: $0) }
        let refusals: [MoveDestination.Refusal] = [.current, .itself, .insideItself, .repeatedUUID]
        let resources = restored.map(PlaceMessage.text) + restored.map(PlaceMessage.title) + [PlaceMessage.title(.refused(.gone))]
            + refusals.map(PlaceMessage.caption)
            + [PlaceMessage.prompt(nil), PlaceMessage.prompt("a"), PlaceMessage.moved(to: "a"), PlaceMessage.inside("a")]
        for resource in resources {
            let french = try SaveMessageTests.french(resource)
            #expect(french != "MISSING", "\(resource.key)")
            #expect(french.components(separatedBy: "%@").count == resource.key.components(separatedBy: "%@").count, "\(resource.key)")
        }
    }

    @Test("Each place a restored item can go to has its own words, with the item's name then the group's")
    func places() {
        let texts = Self.fallbacks.map { String(localized: PlaceMessage.text(.restored(name: "Item", group: "Home", fallback: $0))) }
        #expect(Set(texts).count == texts.count, "the reason for the top group is the true one")
        for text in texts {
            let item = text.range(of: "Item"), home = text.range(of: "Home")
            #expect(item != nil && home != nil)
            if let item, let home { #expect(item.upperBound < home.lowerBound) }
            // An item restored out of a deleted group goes where it was before that group: not its "original" one.
            #expect(!text.localizedCaseInsensitiveContains("origin"))
        }
    }

    #if canImport(UIKit)
    @Test("Whatever the names, the alert shows them as they are", arguments: SaveFailureAlertTests.names)
    func namesInTheAlert(name: String) async throws {
        let places = PlacesModel(unlock: try await EntryEditorTests.opened())
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Color.clear.modifier(PlacesPresentation(places: places)))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        places.notice = .restored(name: name, group: name + "2", fallback: nil)
        for _ in 0..<500 where !(window.rootViewController?.presentedViewController is UIAlertController) {
            try await Task.sleep(for: .milliseconds(20))
        }
        let alert = try #require(window.rootViewController?.presentedViewController as? UIAlertController)
        #expect(alert.message?.contains(name) == true, "\(alert.message ?? "")")
        #expect(alert.message?.contains(name + "2") == true)
        places.notice = nil
    }

    @Test("The editor's way out starts once its alert has left the screen: a second alert would be dropped (review of #298)")
    func afterTheAlert() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let alert = UIAlertController(title: "First", message: nil, preferredStyle: .alert)
        window.rootViewController?.present(alert, animated: false)
        for _ in 0..<500 where alert.presentingViewController == nil { try await Task.sleep(for: .milliseconds(20)) }
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            alert.dismiss(animated: true)
        }
        await AlertsOnScreen.gone()
        #expect(alert.presentingViewController == nil)
        let chrome = try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/EditorChrome.swift"), encoding: .utf8)
        let order = #"await AlertsOnScreen\.gone\(\)[^}]*\}\s*recovering = false\s*if recovery\.action\(\) \{ close\(\) \}"#
        #expect(try DesignSystemTests.count(order, in: chrome) == 1)
        #expect(try DesignSystemTests.count(#"recovery\.action\(\)"#, in: chrome) == 1, "never from the alert's button")
    }
    #endif

    @Test("Restore and Move are buttons of the entry's screen, the top group's Edit is in the list's header: no menu hides them (#193)")
    func visible() throws {
        func source(_ name: String) throws -> String {
            try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/\(name).swift"), encoding: .utf8)
        }
        let detail = try source("EntryDetailView"), outline = try source("DatabaseOutlineView")
        for button in [#"Button("Restore", systemImage"#, #"Button("Move…", systemImage"#] { #expect(detail.contains(button)) }
        #expect(!detail.contains("secondaryAction") && !detail.contains("Menu("))
        #expect(outline.contains(#"Button("Edit Top Group", systemImage"#))
    }

    @Test("Names go to the screen verbatim, never as Markdown (source scan)")
    func verbatim() throws {
        let text = try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/GroupPickerView.swift"), encoding: .utf8)
        #expect(text.contains("Text(verbatim: UnlockModel.shownName(destination.name))"))
        #expect(text.contains("Text(verbatim: String(localized: PlaceMessage.prompt(model.name)))"))
        #expect(text.contains("Text(verbatim: String(localized: PlaceMessage.text(notice)))"))
        #expect(!text.contains("confirmationDialog"), "it crashed at the largest text size (#295)")
    }
}
