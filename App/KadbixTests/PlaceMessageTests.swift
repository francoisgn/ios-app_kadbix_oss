// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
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

    /// Each kind of question: an entry, an empty group, a group, the bin's contents; in the bin, or with the bin off.
    static let questions: [DeletionQuestion] = [true, false].flatMap { isInBin in
        [asked(.object(.entry(UUID())), isInBin, 1, 0), asked(.object(.group(UUID())), isInBin, 0, 0),
         asked(.object(.group(UUID())), isInBin, 12, 1)]
    } + [asked(.binContents, true, 1, 2)]

    static func asked(_ target: DeletionTarget, _ isInBin: Bool, _ entries: Int, _ groups: Int) -> DeletionQuestion {
        let deletion = Deletion(outcome: .deleted, isInBin: isInBin, entries: entries, groups: groups)
        return DeletionQuestion(target: target, name: "Item", deletion: deletion, visit: .init(open: 1, closes: 0))
    }

    @Test("The question says that it is for good, what goes and how much, and that the bin is off when it is (#299)")
    func question() {
        let texts = Self.questions.map(PlaceMessage.text)
        #expect(Set(texts).count == texts.count)
        // The words are checked in English, by their key; the simulator may be in another language.
        for (question, text) in zip(Self.questions, texts) {
            let loss = PlaceMessage.loss(question).key
            #expect(loss.contains("for good") && loss.contains("cannot be undone"))
            #expect(text.contains(String(localized: PlaceMessage.binIsOff)) == !question.deletion.isInBin)
            #expect(text.contains("Item") == (question.target != .binContents))
        }
        #expect(texts[2].contains(PlaceMessage.count(entries: 12, groups: 1)))
        #expect(texts[6].contains(PlaceMessage.count(entries: 1, groups: 2)))
        let counts = [(12, 1), (1, 2), (1, 0), (2, 0), (0, 1)].map(PlaceMessage.count)
        #expect(Set(counts).count == 5 && counts[0].contains("12") && !counts[2].contains("0"))
        #expect(PlaceMessage.title(Self.questions[6]).key != PlaceMessage.title(Self.questions[0]).key)
    }

    @Test("The identifier that repeats may be the one of a group above: every text about a group says so (#300, point 7)",
          arguments: [PlaceMessage.text(.restored(name: "a", group: "b", fallback: .repeatedUUID)), PlaceMessage.caption(.repeatedUUID),
                      PlaceMessage.reason(.destinationShared), PlaceMessage.reason(.binShared)])
    func groupAbove(text: LocalizedStringResource) throws {
        #expect(text.key.contains("above it"), "\(text.key)")
        #expect(try SaveMessageTests.french(text).contains("au-dessus"), "\(text.key)")
    }

    @Test("What went to the bin is named, counted, and said to be restorable")
    func recycled() {
        let entry = PlaceMessage.text(.recycled(name: "Item", entries: 0, groups: 0))
        let group = PlaceMessage.text(.recycled(name: "Item", entries: 1, groups: 3))
        #expect(entry.key.contains("You can restore it") && group.key.contains("You can restore it"))
        #expect(String(localized: entry).contains("Item"))
        #expect(String(localized: group).contains("Item"))
        #expect(String(localized: group).contains(PlaceMessage.count(entries: 1, groups: 3)))
    }

    @Test("Every text of a delete is translated, with as many names and counts as in English")
    func deletionTranslated() throws {
        let one = Self.questions[0], group = Self.questions[2], bin = Self.questions[6]
        let resources = Self.questions.map(PlaceMessage.loss) + [PlaceMessage.binIsOff]
            + [one, bin].flatMap { [PlaceMessage.title($0), PlaceMessage.action($0), PlaceMessage.deleted($0)] }
            + [PlaceNotice.recycled(name: "a", entries: 0, groups: 0), .recycled(name: "a", entries: 1, groups: 0)]
                .flatMap { [PlaceMessage.text($0), PlaceMessage.title($0)] }
        for resource in resources {
            let french = try SaveMessageTests.french(resource)
            #expect(french != "MISSING", "\(resource.key)")
            #expect(french.components(separatedBy: "%@").count == resource.key.components(separatedBy: "%@").count, "\(resource.key)")
        }
        #expect(PlaceMessage.loss(group).key != PlaceMessage.loss(one).key)
        let keys = try LocalizationTests.load().strings.keys
        for key in ["1 entry", "%@ entries", "1 group", "%@ groups", "Recycle Bin"] { #expect(keys.contains(key), "\(key)") }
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
        places.say(.restored(name: name, group: name + "2", fallback: nil))
        for _ in 0..<500 where !(window.rootViewController?.presentedViewController is UIAlertController) {
            try await Task.sleep(for: .milliseconds(20))
        }
        let alert = try #require(window.rootViewController?.presentedViewController as? UIAlertController)
        #expect(alert.message?.contains(name) == true, "\(alert.message ?? "")")
        #expect(alert.message?.contains(name + "2") == true)
        places.noticeRead()
    }

    @Test("The wait for the alerts ends once the last one has left the screen (what follows it: AlertOrderTests)")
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
    }
    #endif

    @Test("Restore, Move, Delete are buttons of the entry's screen, the top group's Edit is in the list's header: no menu (#193)")
    func visible() throws {
        func source(_ name: String) throws -> String {
            try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/\(name).swift"), encoding: .utf8)
        }
        let detail = try source("EntryDetailView"), outline = try source("DatabaseOutlineView")
        for name in ["Restore", "Move…", "Delete Entry"] { #expect(detail.contains("Button(\"\(name)\", systemImage")) }
        #expect(!detail.contains("secondaryAction") && !detail.contains("Menu("))
        #expect(outline.contains(#"Button("Edit Top Group", systemImage"#))
    }

    /// What the views must hold, by file: the model's rules are tested where they are, and this is where the screen follows them.
    static let screenRules: [EntryButtonContrastTests.Rule] = [
        .init(#"if actions\.canMove \{\s*Button\("Move…""#, 1, "no Move on a bin that is off (#300, point 6)"),
        .init(#"if actions\.isBin \{\s*EmptyBinButton\([\s\S]{0,300}?\} else \{[\s\S]{0,200}?Button\("Delete", systemImage"#, 1,
              "the bin has Empty, not Delete"),
        .init(#"PlaceActions\([^)]*recycleBin: actions\.recycleBin\)"#, 1, "the rows know which group is the bin"),
        .init(#"recycleBin: places\?\.unlock\.database\?\.recycleBinGroup"#, 1, "the bin of the vault, on or off"),
        .init(#"\.swipeActions\("#, 3, "a group's, an entry's and the bin's swipe"),
        .init(#"\.swipeActions\(edge: \.trailing, allowsFullSwipe: false\)"#, 3, "a full swipe would delete: it does nothing"),
        .init(#"@State[^\n]*(PlaceNotice|DeletionQuestion)"#, 0, "no name kept in the view: it would outlive a lock")
    ]

    @Test("The rows follow the rules of the bin, a full swipe deletes nothing, and no name stays in the view (review of #316)")
    func screens() throws {
        let text = try ["DatabaseOutlineView", "GroupPickerView"].map {
            try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/\($0).swift"), encoding: .utf8)
        }.joined()
        for rule in Self.screenRules {
            #expect(text.matches(of: try Regex(rule.pattern)).count == rule.count, "\(rule.why)")
        }
    }

    @Test("Names go to the screen verbatim, never as Markdown (source scan)")
    func verbatim() throws {
        let text = try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/GroupPickerView.swift"), encoding: .utf8)
        #expect(text.contains("Text(verbatim: UnlockModel.shownName(destination.name))"))
        #expect(text.contains("Text(verbatim: String(localized: PlaceMessage.prompt(model.name)))"))
        #expect(text.contains("Text(verbatim: String(localized: PlaceMessage.text(notice)))"))
        #expect(text.contains("Text(verbatim: PlaceMessage.text(question))"))
        #expect(!text.contains("confirmationDialog"), "it crashed at the largest text size (#295)")
    }
}
