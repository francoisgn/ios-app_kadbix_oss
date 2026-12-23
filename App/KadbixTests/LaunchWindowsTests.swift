// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// #302, #303: What's New shows once per version, Languages once after a first install; neither twice, neither in a
/// second window.
@MainActor
@Suite("Windows shown at launch")
struct LaunchWindowsTests {
    let defaults: UserDefaults
    let id = UUID()

    init() throws {
        let name = "LaunchWindowsTests-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
    }

    /// Every window one launch shows, in order.
    func launch(_ version: String, notes: Bool = true, usedBefore: Bool = false) -> [LaunchWindow] {
        let windows = LaunchWindows(version: version, hasNotes: notes, usedBefore: usedBefore, defaults: defaults)
        var shown: [LaunchWindow] = []
        while let window = windows.next(for: id), shown.count < 5 { shown.append(window) }
        return shown
    }

    @Test("First launch: What's New, then Languages; the next launch shows nothing")
    func firstLaunch() {
        #expect(launch("1.0") == [.whatsNew, .languages])
        #expect(launch("1.0").isEmpty)
    }

    @Test("First launch after an update: What's New only, once")
    func update() {
        _ = launch("1.0")
        #expect(launch("1.1", usedBefore: true) == [.whatsNew])
        #expect(launch("1.1", usedBefore: true).isEmpty)
    }

    @Test("Kadbix was used before it had these windows: What's New, not Languages")
    func usedBefore() {
        #expect(launch("1.0", usedBefore: true) == [.whatsNew])
        #expect(launch("1.0", usedBefore: true).isEmpty)
    }

    @Test("Closed between the two windows: Languages shows at the next launch, even after a vault was added")
    func interrupted() {
        let first = LaunchWindows(version: "1.0", hasNotes: true, usedBefore: false, defaults: defaults)
        #expect(first.next(for: id) == .whatsNew)
        #expect(launch("1.0", usedBefore: true) == [.languages])
        #expect(launch("1.0", usedBefore: true).isEmpty)
    }

    @Test("A version without notes opens no empty window, and the next one with notes does")
    func noNotes() {
        #expect(launch("1.0", notes: false) == [.languages])
        #expect(launch("1.1", notes: true, usedBefore: true) == [.whatsNew])
    }

    @Test("A damaged stored version counts as not seen, never as a first install")
    func damaged() {
        defaults.set(42, forKey: LaunchWindows.seenVersionKey)
        #expect(launch("1.0") == [.whatsNew])
        #expect(launch("1.0").isEmpty)
    }

    @Test("A second window of the app (iPad) shows nothing while the first one is at it")
    func secondWindow() {
        let windows = LaunchWindows(version: "1.0", hasNotes: true, usedBefore: false, defaults: defaults)
        #expect(windows.next(for: id) == .whatsNew)
        #expect(windows.next(for: UUID()) == nil)
        #expect(windows.next(for: id) == .languages)
        #expect(windows.next(for: UUID()) == nil)
    }

    @Test("A message about a save comes first (#287): nothing is shown meanwhile, and nothing is lost")
    func held() {
        let windows = LaunchWindows(version: "1.0", hasNotes: true, usedBefore: false, defaults: defaults)
        #expect(windows.next(for: id, isHeld: true) == nil)
        #expect(windows.next(for: id) == .whatsNew)
        #expect(windows.next(for: id, isHeld: true) == nil)
        #expect(windows.next(for: id) == .languages)
    }

    @Test("Traces of an earlier use: a list of vaults, or a stored choice; none on a new install")
    func traces() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let store = VaultLibraryStore(folder: folder)
        #expect(!LaunchWindows.usedBefore(store: store, defaults: defaults))
        for key in [RevealMode.key, ClipboardLifetime.key, GeneratorModel.modeKey] {
            defaults.set("x", forKey: key)
            #expect(LaunchWindows.usedBefore(store: store, defaults: defaults), "\(key)")
            defaults.removeObject(forKey: key)
        }
        try store.save(VaultLibrary())
        #expect(LaunchWindows.usedBefore(store: store, defaults: defaults))
        try FileManager.default.removeItem(at: folder)
    }

    @Test("The windows open from My Vaults, never from the vault's screens, and wait for what must be said of a save")
    func homeOnly() throws {
        for (name, text) in try DesignSystemTests.sources() where name.contains("/Views/") {
            let modifier = #"\.modifier\(LaunchWindowsPresentation\(windows: launchWindows, isHeld: isBusy\)\)"#
            let uses = try DesignSystemTests.count(modifier, in: text)
            #expect(uses == (name.hasSuffix("/MyVaultsView.swift") ? 1 : 0), "\(name)")
            let holds = try DesignSystemTests.count(#"holdsLaunchWindows: session\.holdsLaunchWindows,"#, in: text)
            #expect(holds == (name.hasSuffix("/RootView.swift") ? 1 : 0), "\(name)")
            // Settings and the generator, sheets of My Vaults: the launch window would take their place (review of #312, F2).
            let condition = #"isBusy: Bool \{ holdsLaunchWindows \|\| showsSettings \|\| generator != nil \}"#
            let busy = try DesignSystemTests.count(condition, in: text)
            #expect(busy == (name.hasSuffix("/MyVaultsView.swift") ? 1 : 0), "\(name)")
        }
    }
}

/// #302: the notes of each version, in one file.
@Suite("What's New notes")
struct ReleaseNotesTests {
    @Test("The version being built has its notes: add them to ReleaseNotes.swift when MARKETING_VERSION changes")
    func runningVersion() {
        #expect(ReleaseNotes.all.contains { $0.version == AppVersionInfo.current.version }, "\(AppVersionInfo.current.version)")
        #expect(ReleaseNotes.all.first?.version == AppVersionInfo.current.version, "newest first")
    }

    @Test("Each version once, with at least one note")
    func wellFormed() {
        #expect(Set(ReleaseNotes.all.map(\.version)).count == ReleaseNotes.all.count)
        for notes in ReleaseNotes.all { #expect(!notes.items.isEmpty, "\(notes.version)") }
    }

    @Test("A version without notes shows the newest ones in Settings")
    func fallback() {
        #expect(ReleaseNotes.shown(for: "999").version == ReleaseNotes.all.first?.version)
    }

    @Test("Every note is in the catalog, so in French too")
    func translated() throws {
        let keys = Set(try LocalizationTests.load().strings.keys)
        for item in ReleaseNotes.all.flatMap(\.items) {
            #expect(keys.contains(item.title.key), "\(item.title.key)")
            #expect(keys.contains(item.text.key), "\(item.text.key)")
        }
    }
}
