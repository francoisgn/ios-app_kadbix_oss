// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing
@testable import Kadbix

/// LOT-042 (#41) with real files, from the save that meets a conflict to the file read again; and what the screen lists.
@MainActor
@Suite("Merge: files and lists", .timeLimit(.minutes(3)))
struct MergeFileTests {
    /// Another device writes the vault's file, with `password` as its key.
    static func write(_ flow: SaveFlowTests.Flow, password: String? = nil, _ change: (inout Database) throws -> Void) throws {
        var database = try #require(flow.unlock.saving?.base)
        try change(&database)
        let context = try #require(flow.unlock.saving)
        let key = try password.map { try CompositeKey(password: $0, keyFile: nil) } ?? context.key
        try KDBXDatabase.save(database, key: key, options: context.saveOptions).write(to: flow.url, options: .atomic)
    }

    static func add(_ title: String, to database: inout Database) throws {
        try database.add(ImportFixture.entry(title), to: database.root.uuid, now: KDBXTimestamp(.now))
    }

    @Test("Edited on both devices: merged, the file holds both; its other version is in the backups; the next save has no conflict",
          arguments: [false, true])
    func endToEnd(isAutomatic: Bool) async throws {
        let flow = try await SaveFlowTests.Flow(keepRunning: { _ in {} })
        flow.session.announce = { _ in }
        flow.session.mergesAutomatically = isAutomatic
        try flow.edit("Mine")
        try Self.write(flow) { try Self.add("From the other device", to: &$0) }
        let theirs = try Data(contentsOf: flow.url)
        let outcome = await flow.session.save()
        if isAutomatic {
            guard case .saved = outcome else {
                Issue.record("\(outcome)")
                return
            }
        } else {
            let merge = try #require(flow.session.merges.flow)
            await merge.task?.value
            #expect(try MergeSetup.listing(merge).fromFile.map(\.item.name) == ["From the other device"])
            merge.merge()
            await merge.task?.value
        }
        #expect(flow.session.merges.flow == nil && !flow.unlock.hasUnsavedChanges)
        for vault in [flow.unlock.database, try await VaultOpenTests.opened(flow.url).database] {
            #expect(vault?.root.name == "Mine")
            #expect(ImportFixture.allTitles(vault).contains("From the other device"))
        }
        let row = try #require(flow.session.openRow?.id)
        let store = try VaultBackupFolder.store(for: row, in: flow.backups)
        #expect(try store.list().map { try store.contents(of: $0) } == [theirs])
        try flow.edit("Later")
        guard case .saved = await flow.session.save() else {
            Issue.record("a conflict with our own merge")
            return
        }
    }

    @Test("Its password was changed elsewhere: typed once, the merged file opens with the new one only")
    func newPassword() async throws {
        let flow = try await SaveFlowTests.Flow(keepRunning: { _ in {} })
        flow.session.announce = { _ in }
        try flow.edit("Mine")
        try Self.write(flow, password: "changed there") { database in
            database.meta.masterKeyChanged = KDBXTimestamp(.now)
            try Self.add("From the other device", to: &database)
        }
        guard case .failed(.conflict) = await flow.session.save() else {
            Issue.record("no conflict")
            return
        }
        let merge = try #require(flow.session.merges.flow)
        await merge.task?.value
        #expect(merge.step == .locked(nil))
        merge.password = "changed there"
        merge.unlockFile()
        await merge.task?.value
        merge.merge()
        await merge.task?.value
        #expect(!flow.unlock.hasUnsavedChanges)
        let written = try Data(contentsOf: flow.url), options = DatabaseOpener.options()
        let opened = try DatabaseOpener.openDatabase(written, password: "changed there", options: options)
        #expect(opened.root.name == "Mine" && ImportFixture.allTitles(opened).contains("From the other device"))
        #expect(throws: DatabaseOpenError.wrongPassword) {
            try DatabaseOpener.openDatabase(written, password: DatabaseOpenerTests.password(), options: options)
        }
    }

    // MARK: The lists

    /// One edit on each side of the entry "One", then the plan's lists.
    static func listing(mine: (inout Entry) -> Void, theirs: (inout Entry) -> Void) throws -> MergeListing {
        var base = try UnlockModelTests.database()
        base.root.entries = [ImportFixture.entry("One", password: "secret-base")]
        func edited(_ seconds: Double, _ change: (inout Entry) -> Void) throws -> Database {
            var database = base
            var entry = try #require(database.root.entries.first)
            change(&entry)
            try database.update(entry, now: KDBXTimestamp(Date.now.addingTimeInterval(seconds)))
            return database
        }
        return MergeListing(try edited(10, mine).mergePlan(with: edited(20, theirs), base: base))
    }

    @Test("A question shows the values that differ, never a hidden one: password, protected field, one-time-password seed")
    func hiddenValues() throws {
        func fields(_ side: String) -> [EntryField] {
            [EntryField(key: "Title", value: .plain("Title \(side)")), EntryField(key: "Password", value: .plain("secret-\(side)")),
             EntryField(key: "PIN", value: .secret("secret-\(side)")), EntryField(key: "otp", value: .plain("secret-\(side)")),
             EntryField(key: "Site", value: .plain("site \(side)"))]
        }
        let listing = try Self.listing(mine: { $0.fields = fields("a") }, theirs: { $0.fields = fields("b") })
        let question = try #require(listing.questions.first)
        #expect(question.mine.values.map(\.text) == ["Title a", "site a"] && question.theirs.values.map(\.text) == ["Title b", "site b"])
        #expect(question.named == [.field("Password"), .field("PIN"), .field("otp")])
        var dumped = ""
        dump(listing, to: &dumped)
        #expect(!dumped.contains("secret"))
        #expect(question.suggested == .theirs && listing.fromFile.isEmpty && listing.toFile.isEmpty, "shown once")
    }

    @Test("Two long notes that start alike: each version is listed from the first difference")
    func longNotes() throws {
        let start = String(repeating: "the same line\n", count: 20)
        let listing = try Self.listing(
            mine: { $0.fields.append(EntryField(key: "Notes", value: .plain(start + "mine"))) },
            theirs: { $0.fields.append(EntryField(key: "Notes", value: .plain(start + "theirs"))) })
        let question = try #require(listing.questions.first)
        #expect(question.mine.values.map(\.text) == ["…mine"] && question.theirs.values.map(\.text) == ["…theirs"])
    }

    @Test("A key that a file repeats: the value that differs is shown, not the first one")
    func repeatedKey() throws {
        func sites(_ second: String) -> [EntryField] { ["same", second].map { EntryField(key: "Site", value: .plain($0)) } }
        let listing = try Self.listing(mine: { $0.fields += sites("mine") }, theirs: { $0.fields += sites("theirs") })
        let question = try #require(listing.questions.first)
        #expect(question.mine.values.map(\.text) == ["mine"] && question.theirs.values.map(\.text) == ["theirs"])
        // Two spellings of one accent: the engine tells them apart, and neither is said to be empty.
        let accents = try Self.listing(mine: { $0.fields += sites("\u{E9}") }, theirs: { $0.fields += sites("e\u{301}") })
        let accent = try #require(accents.questions.first)
        #expect(accent.mine.values.map(\.text) == ["\u{E9}"] && accent.theirs.values.map(\.text) == ["\u{E9}"])
    }

    @Test("Two spellings of one accent in a field's name are two fields: each side shows its own")
    func accentedKeys() throws {
        let listing = try Self.listing(
            mine: { $0.fields.append(EntryField(key: "\u{E9}", value: .plain("mine"))) },
            theirs: { $0.fields.append(EntryField(key: "e\u{301}", value: .plain("theirs"))) })
        let question = try #require(listing.questions.first)
        #expect(question.mine.values.map(\.text) == ["mine", ""] && question.theirs.values.map(\.text) == ["", "theirs"])
    }

    @Test("A setting in conflict: each side with its date and what it is, the recycle bin in words")
    func settings() throws {
        let base = try UnlockModelTests.database()
        var mine = base, theirs = base
        let (early, late) = (KDBXTimestamp(Date.now.addingTimeInterval(10)), KDBXTimestamp(Date.now.addingTimeInterval(20)))
        (mine.meta.databaseName, mine.meta.databaseNameChanged) = ("Mine", early)
        (theirs.meta.databaseName, theirs.meta.databaseNameChanged) = ("Theirs", late)
        (mine.meta.recycleBinEnabled, mine.meta.recycleBinUUID, mine.meta.recycleBinChanged) = (true, base.root.uuid, late)
        (theirs.meta.recycleBinEnabled, theirs.meta.recycleBinUUID, theirs.meta.recycleBinChanged) = (false, nil, early)
        let questions = MergeListing(try mine.mergePlan(with: theirs, base: nil)).questions
        let name = try #require(questions.first { $0.item.kind == .setting(.name) })
        #expect(name.mine.modified == early.date && name.theirs.modified == late.date)
        #expect(name.mine.values.map(\.text) == ["Mine"] && name.theirs.values.map(\.text) == ["Theirs"])
        let bin = try #require(questions.first { $0.item.kind == .setting(.recycleBin) })
        #expect(bin.mine.values.first?.text.contains(UnlockModel.shownName(base.root.name)) == true)
        #expect(bin.theirs.values.map(\.text) == [String(localized: "Turned off")])
        theirs.meta.recycleBinUUID = base.root.uuid
        let named = try #require(MergeListing(try mine.mergePlan(with: theirs, base: nil)).questions.first {
            $0.item.kind == .setting(.recycleBin)
        })
        let text = try #require(named.theirs.values.first?.text)
        #expect(text.contains(UnlockModel.shownName(base.root.name)) && text != named.mine.values.first?.text)
    }

    @Test("An icon in conflict is only named: the screen shows neither image (the page Merge Rules says so)")
    func iconNamedOnly() throws {
        let base = try UnlockModelTests.database(), id = UUID()
        var mine = base, theirs = base
        mine.meta.customIcons = [CustomIcon(uuid: id, data: [1])]
        theirs.meta.customIcons = [CustomIcon(uuid: id, data: [2])]
        let question = try #require(MergeListing(try mine.mergePlan(with: theirs, base: nil)).questions.first {
            $0.item.kind == .setting(.icon(id))
        })
        #expect(question.mine.values.isEmpty && question.theirs.values.isEmpty)
    }

    @Test("Protected on one side only: hidden on both")
    func protectedOnOneSide() throws {
        let listing = try Self.listing(
            mine: { $0.fields.append(EntryField(key: "Code", value: .plain("secret"))) },
            theirs: { $0.fields.append(EntryField(key: "Code", value: .secret("other"))) })
        #expect(listing.questions.first?.named == [.field("Code")] && listing.questions.first?.mine.values.isEmpty == true)
    }

    @Test("Several changes of one item make one row; what comes from the file and what goes to it are apart")
    func rows() throws {
        var base = try UnlockModelTests.database()
        let sub = Group(name: "Sub")
        base.root.groups = [sub]
        base.root.entries = [ImportFixture.entry("One"), ImportFixture.entry("Two")]
        base.meta.recycleBinEnabled = false
        var mine = base, theirs = base
        let two = try #require(base.root.entries.last?.uuid)
        try mine.deleteEntry(two, recycleBinName: "", now: KDBXTimestamp(.now))
        try MergeSetup.rename("One", "New", in: &theirs, after: 5)
        try theirs.moveEntry(try #require(MergeSetup.entry("New", in: theirs)?.uuid), to: sub.uuid, now: KDBXTimestamp(.now))
        let listing = MergeListing(try mine.mergePlan(with: theirs, base: base))
        #expect(listing.questions.isEmpty)
        let row = try #require(listing.fromFile.first)
        #expect(listing.fromFile.count == 1 && Set(row.kinds) == [.edited, .moved] && row.place == "Sub" && row.item.name == "New")
        #expect(listing.toFile.map(\.kinds) == [[.deleted]] && listing.toFile.map(\.item.name) == ["Two"])
    }

    // MARK: The words

    nonisolated static let kinds: [MergeConflict.Kind] = [
        .edited, .moved, .nested, .deletedBy(.mine), .deletedBy(.theirs), .recycledBy(.mine), .recycledBy(.theirs)
    ]

    @Test("Every kind of conflict has its words, its choices and its rule, in French too; the two choices never read the same",
          arguments: kinds)
    func questionWords(kind: MergeConflict.Kind) throws {
        #expect(try SaveMessageTests.french(MergeMessage.kind(kind)) != "MISSING")
        for item in [MergeListing.ItemKind.entry, .group, .setting(.name)] {
            #expect(try SaveMessageTests.french(MergeMessage.rule(kind, for: item)) != "MISSING")
        }
        let choices = MergeSide.allCases.map { MergeMessage.choice($0, for: kind, place: nil) }
        #expect(choices[0].key != choices[1].key)
        for choice in choices + [MergeMessage.choice(.mine, for: kind, place: "Sub")] {
            #expect(try SaveMessageTests.french(choice) != "MISSING", "\(choice.key)")
        }
    }

    @Test("Deleting is only ever the choice of the side that deleted")
    func deletionWords() {
        for side in MergeSide.allCases {
            #expect(MergeMessage.choice(side, for: .deletedBy(side), place: nil).key == "Delete it")
            #expect(MergeMessage.choice(side.other, for: .deletedBy(side), place: nil).key == "Keep it")
        }
    }

    @Test("Failures, changes and the summary are translated; the summary leaves out what did not happen")
    func otherWords() throws {
        let failures: [MergeFlow.Failure] = [.open(.damaged), .otherVault, .save(.timeUp), .vaultChanged]
        var texts = failures.map(MergeMessage.failure) + MergeChange.Kind.allCases.map(MergeMessage.change)
        texts += [MergeMessage.title, MergeMessage.intro, MergeMessage.changedAgain, MergeMessage.nothingNew, MergeMessage.automatic,
                  MergeMessage.locked, MergeMessage.editsKept] + MergeSide.allCases.map(MergeMessage.side)
        for text in texts { #expect(try SaveMessageTests.french(text) != "MISSING", "\(text.key)") }
        let base = MergeFixtureVault.base, plan = try base.mergePlan(with: MergeFixtureVault.changed(base), base: base)
        let report = MergeReport(try plan.merged(recycleBinName: "Bin", now: KDBXTimestamp(.now)).summary)
        #expect(MergeMessage.lines(report).map(\.number) == [1])
        #expect(try SaveMessageTests.french(#require(MergeMessage.lines(report).first).label) != "MISSING")
        #expect(MergeMessage.names([.field("otp"), .field("TOTP Seed"), .field("Site")]).components(separatedBy: "Site").count == 2)
    }
}

/// The smallest vault, and the same with one more entry.
private enum MergeFixtureVault {
    static let base = Database(
        formatVersion: FormatVersion(major: 4, minor: 0), meta: Meta(), root: Group(name: "Root"), deletedObjects: [], binaries: [],
        unknown: UnknownXML(), saveSettings: nil)

    static func changed(_ base: Database) throws -> Database {
        var database = base
        try database.add(Entry(fields: [EntryField(key: "Title", value: .plain("New"))]), to: base.root.uuid, now: KDBXTimestamp(.now))
        return database
    }
}
