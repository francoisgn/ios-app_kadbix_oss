// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Testing
@testable import Kadbix

/// The master password left empty (owner, 2026-12-29, #42): warned about, confirmed, and the vault opens again.
extension CreateVaultTests {
    @Test("Left empty: the form says what it means, with and without a key file; nothing starts before the answer")
    func emptyPasswordAsks() throws {
        let model = try Bench().model()
        #expect(model.emptyPassword == .opensForAnyone && model.canCreate)
        model.create()
        #expect(model.emptyPasswordQuestion == .opensForAnyone && model.step == .editing && model.task == nil)
        model.emptyPasswordQuestion = nil
        #expect(model.step == .editing, "Cancel")
        model.keyFileURL = URL(filePath: "/any.key")
        #expect(model.emptyPassword == .keyFileAlone)
        // Answered for a vault that is no longer the one described: nothing is made.
        model.createWithoutPassword(.opensForAnyone)
        #expect(model.step == .editing && model.task == nil)
        model.typed(" ", shown: true)
        #expect(model.emptyPassword == nil, "a space is a password")
        model.createWithoutPassword(.keyFileAlone)
        #expect(model.step == .editing && model.task == nil)
    }

    @Test("A password, weak or not, is never asked about")
    func typedPasswordNotAsked() async throws {
        let bench = try Bench()
        let model = bench.model()
        Self.fill(model, "a")
        await Self.encrypted(model)
        #expect(model.emptyPasswordQuestion == nil && model.step == .choosingPlace)
        // Erased as the app leaves the screen: the vault being made still has its password, and the form does not say otherwise.
        model.clearFields()
        #expect(model.emptyPassword == nil)
        model.placeCancelled()
        #expect(model.emptyPassword == .opensForAnyone)
    }

    @Test("Leaving the screen or locking drops the question with the fields", arguments: [false, true])
    func questionDropped(locks: Bool) throws {
        let model = try Bench().model()
        model.create()
        if locks { model.lock() } else { model.clearFields() }
        #expect(model.emptyPasswordQuestion == nil && model.step == .editing && model.task == nil)
    }

    @Test("Cancel, or a lock, while the question goes away: back to the sheet at once, no file, no dialog", arguments: [false, true])
    func stoppedAfterAnswer(locks: Bool) async throws {
        let bench = try Bench()
        let prepared = TestEvent()
        // Longer than the suite's time limit: a stop that waited for its end would fail there.
        let model = bench.model(prepare: { request, control in
            let made = await CreateVaultTests.prepareLight(request, control)
            prepared.signal()
            return made
        }, pause: .seconds(600))
        model.create()
        model.createWithoutPassword(.opensForAnyone)
        #expect(await prepared.wait())
        #expect(model.step == .encrypting && !model.isChoosingPlace, "the dialog waits for the alert to go")
        if locks { model.lock() } else { model.stop() }
        await model.task?.value
        #expect(model.step == .editing && !model.isChoosingPlace && model.failure == nil)
        #expect(bench.leftovers().isEmpty && bench.created.isEmpty)
    }

    @Test("Without a password, confirmed: the vault opens on an empty field, and with nothing else", arguments: [false, true])
    func createdWithoutPassword(hasKeyFile: Bool) async throws {
        let bench = try Bench()
        let model = bench.model()
        let keyFile = try hasKeyFile ? bench.sandbox.file("any.key") : nil
        model.keyFileURL = keyFile
        model.create()
        model.createWithoutPassword(try #require(model.emptyPasswordQuestion))
        #expect(model.step == .encrypting && model.emptyPasswordQuestion == nil)
        await model.task?.value
        #expect(model.step == .choosingPlace)
        let url = try await bench.place(model)
        #expect(bench.created.count == 1 && bench.created.first?.password.isEmpty == true && model.failure == nil)
        _ = try await UnlockModel.openFile(url, credentials: .init(password: "", keyFile: keyFile)).get()
        // The form KeePass and KeePassXC open without a question too: no password at all with a key file (KDBX-NOTES G41).
        let data = try Data(contentsOf: url)
        let read = try keyFile.map { try KeyFile(contentsOf: $0) }
        _ = try KDBXDatabase.open(
            data, key: CompositeKey(password: hasKeyFile ? nil : "", keyFile: read), options: DatabaseOpener.options())
        var wrong = [UnlockModel.Credentials(password: "a", keyFile: keyFile)]
        if hasKeyFile { wrong.append(.init(password: "")) }
        for credentials in wrong {
            let result = await UnlockModel.openFile(url, credentials: credentials)
            #expect(throws: DatabaseOpenError.wrongPassword) { try result.get() }
        }
    }

    @Test("What is said: each case has its own words, the same in the form and in the question")
    func emptyPasswordWords() throws {
        let anyone = String(localized: CreateVaultMessage.warning(.opensForAnyone))
        let keyFile = String(localized: CreateVaultMessage.warning(.keyFileAlone))
        #expect(anyone != keyFile)
        let view = try String(contentsOf: DesignSystemTests.app.appending(path: "Kadbix/Views/CreateVaultView.swift"), encoding: .utf8)
        #expect(try DesignSystemTests.count(#"Text\(CreateVaultMessage\.warning\("#, in: view) == 2)
        // An alert: with this much text a confirmation dialog crashed at the largest text size (#295).
        #expect(try DesignSystemTests.count(#"\.alert\(\s*Text\("Create this vault without a master password\?"\)"#, in: view) == 1)
    }
}
