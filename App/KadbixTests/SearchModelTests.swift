// SPDX-License-Identifier: MPL-2.0
import Foundation
import Observation
import SwiftUI
import Testing
#if os(iOS)
import UIKit
#endif
@testable import KDBXKit
@testable import Kadbix

/// The search field of the open vault (LOT-024 part 1) with what the vault can do since: edits, deletes, moves, the bin,
/// every way to lock, My Vaults. Rules: docs/lots/LOT-024-browse-search.md. Fixture: `Places` (Root ─ Top, A ─ In A, A ─ B
/// (empty), Bin ─ Known, Lost, Old ─ Older).
@MainActor
@Suite("Search of the open vault", .timeLimit(.minutes(1)))
struct SearchModelTests {
    typealias Places = PlacesModelTests

    static func titles(_ session: VaultSession) -> [String]? { session.search.results?.map(\.row.title) }

    /// Sets a field of an entry through its editor, as the entry's screen does.
    static func edit(_ id: UUID, in session: VaultSession, _ change: (EntryEditorModel) -> Void) throws {
        let editor = try #require(session.entryEditor(id))
        change(editor)
        #expect(editor.save())
    }

    @Test("Nothing typed, spaces or a lone accent (#164): no search, the list shows")
    func nothingToSearch() async throws {
        let session = try await Places.fixture().session
        for query in ["", "  ", "\u{301}", "\u{64E}", "\u{FE0F}"] {
            session.search.query = query
            #expect(session.search.results == nil)
        }
        session.search.query = "nowhere"
        #expect(session.search.results?.isEmpty == true, "a search that finds nothing is still a search")
    }

    @Test("An entry opened from the results and renamed: the results follow, the query stays")
    func editedTitle() async throws {
        let fixture = try await Places.fixture()
        let session = fixture.session
        session.search.query = "in a"
        #expect(Self.titles(session) == ["In A"])
        session.path.append(.entry(fixture.inA))
        try Self.edit(fixture.inA, in: session) { $0.draft.title.text = "Renamed" }
        #expect(session.search.query == "in a")
        #expect(Self.titles(session) == [])
        session.search.query = "renamed"
        #expect(Self.titles(session) == ["Renamed"])
        #expect(session.search.results?.first?.path == ["A"])
    }

    @Test("An edit that keeps the title tells the results too: the entry no longer matches, or matches now")
    func editedNotesOnly() async throws {
        let fixture = try await Places.fixture()
        let session = fixture.session
        // A first edit, so that the one below changes nothing else a screen could be told about.
        try Self.edit(fixture.top, in: session) { $0.draft.notes.text = "bakery" }
        session.search.query = "bakery"
        #expect(Self.titles(session) == ["Top"])
        let told = EditRefreshTests.Flag()
        withObservationTracking { _ = session.search.results } onChange: { told.set() }
        try Self.edit(fixture.top, in: session) { $0.draft.notes.text = "butcher" }
        #expect(told.value, "observers of the results are told")
        #expect(Self.titles(session) == [])
        session.search.query = "butcher"
        #expect(Self.titles(session) == ["Top"])
    }

    @Test("A password typed in an editor is never found, nor the one it replaced")
    func editedPassword() async throws {
        let fixture = try await Places.fixture()
        for password in ["first-secret", "second-secret"] {
            try Self.edit(fixture.top, in: fixture.session) { $0.draft.password.text = password }
        }
        #expect(fixture.unlock.database?.entry(fixture.top)?.history.isEmpty == false, "the first one is in the history")
        for query in ["first-secret", "second-secret"] {
            fixture.session.search.query = query
            #expect(Self.titles(fixture.session) == [])
        }
    }

    @Test("Deleted to the bin from its screen: gone from the results, which are on screen again; restored, it is back")
    func deletedAndRestored() async throws {
        let fixture = try await Places.fixture()
        let session = fixture.session
        session.search.query = "in a"
        session.path.append(.entry(fixture.inA))
        fixture.places.startDelete(.object(.entry(fixture.inA)))
        #expect(session.path == [.vault])
        #expect(session.search.query == "in a")
        #expect(Self.titles(session) == [])
        fixture.places.restore(.entry(fixture.inA))
        #expect(Self.titles(session) == ["In A"])
    }

    @Test("Moved to another group: the result says the new place")
    func moved() async throws {
        let fixture = try await Places.fixture()
        fixture.session.search.query = "top"
        #expect(fixture.session.search.results?.first?.path == [])
        fixture.places.startMove(.entry(fixture.top))
        let picker = try #require(fixture.places.picker)
        #expect(picker.choose(try Places.row(fixture.groupB, picker)))
        #expect(fixture.session.search.results?.first?.path == ["A", "B"])
        #expect(fixture.session.search.results?.first?.groups == [fixture.groupA, fixture.groupB])
    }

    @Test("What is in the bin is not found; a bin turned off is a group as any other, and its results can be restored")
    func bin() async throws {
        for binIsOff in [false, true] {
            let fixture = try await Places.fixture(binIsOff: binIsOff)
            fixture.session.search.query = "older"
            #expect(Self.titles(fixture.session) == (binIsOff ? ["Older"] : []))
            let groups = fixture.session.search.results?.first?.groups
            #expect(groups == (binIsOff ? [fixture.bin, fixture.old] : nil))
        }
    }

    enum Leaving: CaseIterable { case lock, autoLock, deviceLock, back, anotherVault }

    @Test("Every lock and the way back to My Vaults clear the query, and a late word from the field is refused",
          arguments: Leaving.allCases)
    func cleared(how: Leaving) async throws {
        let fixture = try await Places.fixture()
        let session = fixture.session
        session.search.query = "top"
        #expect(Self.titles(session) == ["Top"])
        switch how {
        case .lock: session.requestLock()
        case .autoLock:
            let now = ContinuousClock.now
            session.scenePhaseChanged(.background, at: now)
            session.scenePhaseChanged(.active, at: now.advanced(by: .seconds(24 * 3600)))
        case .deviceLock: session.deviceLocked()
        case .back: session.path = []
        case .anotherVault: session.picked(try fixture.sandbox.file("B.kdbx"))
        }
        #expect(session.isOpened == (how == .back), "back leaves it unlocked")
        #expect(session.search.query.isEmpty)
        #expect(session.search.results == nil)
        // The word being composed, handed over by a field that goes away.
        session.search.query = "late"
        #expect(session.search.query.isEmpty)
        if how == .back {
            session.path = [.vault]
        } else {
            await VaultSessionTests.unlockAndWait(session)
        }
        #expect(session.isOpened)
        #expect(session.search.query.isEmpty, "nothing comes back with the vault")
        session.search.query = "top"
        #expect(Self.titles(session) == ["Top"])
    }

    @Test("Back refused by unsaved changes: the vault is still on screen, and so is its search")
    func refusedBackKeepsTheSearch() async throws {
        let fixture = try await Places.fixture()
        try Self.edit(fixture.top, in: fixture.session) { $0.draft.notes.text = "bakery" }
        fixture.session.search.query = "bakery"
        fixture.session.path = []
        #expect(fixture.session.path == [.vault] && fixture.session.leaveRefused)
        #expect(fixture.session.search.query == "bakery")
    }

    #if os(iOS)
    /// The system's search field on the vault's screen, wherever it puts it.
    static func field(_ view: UIView) -> UISearchTextField? {
        (view as? UISearchTextField) ?? view.subviews.lazy.compactMap { field($0) }.first
    }

    @Test("The field on screen: the keyboard neither corrects nor capitalises, and the field goes with its text on lock")
    func fieldOnScreen() async throws {
        let session = try await Places.fixture().session
        let screen = try VaultBackScreenTests.Screen(session)
        defer { screen.close() }
        func shown() -> UISearchTextField? {
            screen.navigation?.topViewController?.navigationItem.searchController?.searchBar.searchTextField ?? Self.field(screen.window)
        }
        #expect(try await VaultBackScreenTests.reaches { shown() != nil }, "the vault's screen has a search field")
        session.search.query = "top"
        #expect(try await VaultBackScreenTests.reaches { shown()?.text == "top" }, "the field shows the query")
        let field = try #require(shown())
        #expect(field.autocorrectionType == .no, "\(field.autocorrectionType.rawValue)")
        #expect(field.autocapitalizationType == .none, "\(field.autocapitalizationType.rawValue)")
        session.requestLock()
        #expect(try await VaultBackScreenTests.reaches { shown() == nil }, "no search field on the unlock screen")
    }
    #endif
}
