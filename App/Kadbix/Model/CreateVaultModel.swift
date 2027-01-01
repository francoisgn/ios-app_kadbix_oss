// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit
import Observation

/// Creating a vault (LOT-043, docs/lots/LOT-043-create-vault.md): the sheet's fields, then encrypt and verify in memory,
/// let the system's dialog put the file in its place, read it back, compare and decrypt. Only then is it handed over as
/// created. The typed passwords leave memory when the app leaves the screen; the key too when the app locks.
@MainActor
@Observable
final class CreateVaultModel: Identifiable {
    enum Step: Equatable {
        case editing
        /// The key derivation and the check in memory.
        case encrypting
        /// The file waits for the system's dialog.
        case choosingPlace
        /// The file is in its place and is being read back.
        case checking
    }

    /// Why "Choose Where to Save…" is off.
    enum Problem: Equatable {
        case noName, unwritableName, notRepeated, mismatch
    }

    /// What an empty master password means for the vault. Allowed, once the user has confirmed it (owner, 2026-12-29, #42).
    enum EmptyPassword: Equatable {
        /// No key file either: whoever has the file can open it.
        case opensForAnyone
        /// The key file alone protects it.
        case keyFileAlone
    }

    /// Why no vault was created, or why it is not confirmed.
    enum Failure: Error, Equatable {
        case keyFile(DatabaseOpenError)
        case notPlaced(VaultStorageError)
        case engine(VaultCreateError)
        /// The user stopped waiting, or the app locked, once the file was in its place: it was not read back.
        case unchecked
    }

    /// What the sheet asks for. It holds the password, then the key made from it, and shows nothing of them.
    struct Request: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
        let name: String
        let password: TypedPassword
        /// Empty until the key is made.
        let key = NewVaultKey()
        let keyFile: URL?

        init(name: String, password: String, keyFile: URL?) {
            self.name = name
            self.password = TypedPassword(password)
            self.keyFile = keyFile
        }

        var description: String { "Request(keyFile: \(keyFile != nil))" }
        var debugDescription: String { description }
        var customMirror: Mirror { Mirror(self, children: ["hasKeyFile": keyFile != nil], displayStyle: .struct) }
    }

    /// The verified file and the key that opens it, in the holder of its request: a lock erases it whoever keeps this value.
    struct Prepared: Sendable {
        let file: NewVaultFile
        let key: NewVaultKey
    }

    /// A vault that was read back and decrypted, for the session to open. It holds the password, and shows nothing of it.
    struct Created: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
        let url: URL
        let keyFile: URL?
        let vault: OpenedVault
        /// For the offer of Face ID / Touch ID; empty when the vault has none, or when the field was cleared meanwhile.
        var password: String

        var description: String { "Created(keyFile: \(keyFile != nil))" }
        var debugDescription: String { description }
        var customMirror: Mirror { Mirror(self, children: ["hasKeyFile": keyFile != nil], displayStyle: .struct) }
    }

    typealias Preparer = @Sendable (Request, SaveControl) async -> Result<Prepared, Failure>
    typealias Checker = @Sendable (URL, Prepared, SaveControl) async -> Result<OpenedVault, Failure>

    var name: String
    private let proposedName: String
    private(set) var password = ""
    var confirmation = ""
    /// The password was on screen in clear since its last change: no need to type it twice.
    private(set) var wasSeen = false
    /// The exact entropy of a password that comes from the generator; nil once it is edited.
    private var generatedBits: Double?
    var keyFileURL: URL?
    /// The question before a vault is created without a master password, while it is up.
    var emptyPasswordQuestion: EmptyPassword?
    /// `emptyPassword` when the encryption started.
    private var emptyPasswordInMaking: EmptyPassword?
    private(set) var step = Step.editing
    private(set) var failure: Failure?
    /// The system's dialog is up. The system clears it before it says how the dialog ended.
    var isChoosingPlace = false
    /// The file the dialog moves.
    private(set) var temporaryFile: URL?
    /// Kept from the encryption to the check; dropped by a lock.
    private var prepared: Prepared?
    /// The step under way, which the user can stop.
    private var control: SaveControl?
    /// The password handed to the encryption under way, until the key is made.
    private var passwordInMaking: TypedPassword?
    /// The key of the vault being created, from the start of the encryption to the end of the check. What runs only has this
    /// holder, and takes the key once the file is read back.
    private var keyInMaking: NewVaultKey?
    /// The work under way (tests await it).
    private(set) var task: Task<Void, Never>?

    private let prepare: Preparer
    private let check: Checker
    private let folder: URL
    /// What is left to the question's alert to go away.
    private let pause: Duration
    /// Told where the file is as soon as the system says that it is in its place.
    private let landed: @MainActor (URL) -> Void
    /// Given the vault once it is created.
    private let created: @MainActor (Created) -> Void

    init(
        name: String = String(localized: "My Vault"), prepare: @escaping Preparer = CreateVaultModel.prepareFile,
        check: @escaping Checker = CreateVaultModel.checkFile, folder: URL = FileManager.default.temporaryDirectory,
        pause: Duration = SaveFailureAlert.pause, landed: @escaping @MainActor (URL) -> Void = { _ in },
        created: @escaping @MainActor (Created) -> Void
    ) {
        self.name = name
        proposedName = name
        self.landed = landed
        self.prepare = prepare
        self.check = check
        self.folder = folder
        self.pause = pause
        self.created = created
    }

    // MARK: Fields

    /// The password field changed; `shown`: it was in clear.
    func typed(_ text: String, shown: Bool) {
        // By bytes, as the key is made: `==` takes a composed and a decomposed letter as equal.
        guard !text.utf8.elementsEqual(password.utf8) else { return }
        password = text
        wasSeen = shown
        generatedBits = nil
    }

    /// The eye button showed the password.
    func passwordShown() { wasSeen = true }

    /// "Use Password" in the generator, where it was in clear.
    func use(_ generated: String, bits: Double) {
        password = generated
        confirmation = ""
        wasSeen = true
        generatedBits = bits
    }

    var needsConfirmation: Bool { !wasSeen }

    /// What the strength meter shows: exact for a generated password, else an estimate.
    var strengthBits: Double { generatedBits ?? PasswordStrength.estimatedBits(typed: password) }
    var isStrengthExact: Bool { generatedBits != nil }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var problem: Problem? {
        if trimmedName.isEmpty { return .noName }
        if !Group(name: trimmedName).unwritableFields.isEmpty { return .unwritableName }
        // Left empty is a choice: the form warns, and `create()` asks. Something in the second field alone is a mistake.
        guard needsConfirmation, !password.isEmpty || !confirmation.isEmpty else { return nil }
        if confirmation.isEmpty { return .notRepeated }
        // Byte for byte, as the key is made: `==` takes a composed and a decomposed letter as equal.
        return confirmation.utf8.elementsEqual(password.utf8) ? nil : .mismatch
    }

    /// The master password is left empty: what that means; nil: there is one. While a vault is made, it is about that vault:
    /// the field can be erased meanwhile.
    var emptyPassword: EmptyPassword? {
        if isBusy { return emptyPasswordInMaking }
        guard password.isEmpty else { return nil }
        return keyFileURL == nil ? .opensForAnyone : .keyFileAlone
    }

    /// Something was typed or chosen: closing the sheet asks first.
    var hasChanges: Bool { !password.isEmpty || !confirmation.isEmpty || keyFileURL != nil || name != proposedName }

    var isBusy: Bool { step != .editing }
    var canCreate: Bool { problem == nil && !isBusy }

    // MARK: Steps

    /// "Choose Where to Save…": encrypts and verifies, then shows the system's dialog. Without a master password, asks first.
    func create() {
        guard canCreate else { return }
        if let emptyPassword { emptyPasswordQuestion = emptyPassword } else { encrypt() }
    }

    /// "Continue Without Password", in answer to `asked`: goes on only if that is still what the vault would be.
    func createWithoutPassword(_ asked: EmptyPassword) {
        emptyPasswordQuestion = nil
        guard canCreate, emptyPassword == asked else { return }
        encrypt(answered: .now)
    }

    /// `answered`: when the question about the empty password was, if it was asked.
    private func encrypt(answered: ContinuousClock.Instant? = nil) {
        failure = nil
        emptyPasswordInMaking = emptyPassword
        step = .encrypting
        let request = Request(name: trimmedName, password: password, keyFile: keyFileURL)
        passwordInMaking = request.password
        keyInMaking = request.key
        let control = SaveControl()
        self.control = control
        let prepare = prepare
        // SwiftUI drops what is asked for while an alert still goes away: the system's dialog would never come.
        let notBefore = answered.map { $0 + pause }
        task = Task {
            let result = await control.value {
                let made = await prepare(request, control)
                if let notBefore { try? await Task.sleep(until: notBefore, clock: .continuous) }
                return made
            }
            // Stopped, by the user or by a lock: no file exists yet, nothing to say.
            guard let result, !control.isStopped else { return end(nil) }
            switch result {
            case .success(let made): offerPlaces(for: made, named: request.name)
            case .failure(let failure): end(failure)
            }
        }
    }

    private func offerPlaces(for made: Prepared, named name: String) {
        do throws(VaultStorageError) {
            temporaryFile = try NewVaultFolder.write(made.file, named: NewVaultFolder.fileName(for: name), in: folder)
        } catch {
            return end(.notPlaced(error))
        }
        prepared = made
        step = .choosingPlace
        isChoosingPlace = true
    }

    /// The dialog was cancelled: back to the sheet.
    func placeCancelled() { end(nil) }

    /// The dialog moved the file, or could not.
    func placed(_ result: Result<URL, any Error>) {
        switch result {
        case .failure(let error) where (error as? CocoaError)?.code == .userCancelled: placeCancelled()
        case .failure(let error): end(.notPlaced(VaultStorageError(error)))
        case .success(let url):
            landed(url)
            readBack(url)
        }
    }

    private func readBack(_ url: URL) {
        // Locked while the dialog was up: the key is gone, the file cannot be decrypted.
        guard let prepared else { return end(.unchecked) }
        discardTemporaryFile()
        step = .checking
        let control = SaveControl()
        self.control = control
        let check = check
        task = Task {
            let result = await control.value { await check(url, prepared, control) }
            guard let result else { return end(.unchecked) }
            switch result {
            // Locked, or stopped once the check had its answer.
            case .success where self.prepared == nil || control.isStopped: end(.unchecked)
            case .success(let vault):
                let made = Created(url: url, keyFile: keyFileURL, vault: vault, password: password)
                end(nil)
                clearFields()
                created(made)
            case .failure(let failure): end(failure)
            }
        }
    }

    /// Back to the sheet, with the reason if there is one.
    private func end(_ failure: Failure?) {
        discardTemporaryFile()
        prepared = nil
        eraseKey()
        control = nil
        passwordInMaking = nil
        step = .editing
        self.failure = failure
    }

    private func eraseKey() {
        keyInMaking?.erase()
        keyInMaking = nil
    }

    private func discardTemporaryFile() {
        if let temporaryFile { NewVaultFolder.remove(temporaryFile) }
        temporaryFile = nil
    }

    /// Cancel while something runs. The steps end at once, whatever a storage service does.
    /// A dialog that went away without an answer must not hold the sheet either.
    func stop() {
        if step == .choosingPlace, !isChoosingPlace { return placeCancelled() }
        control?.stop()
        passwordInMaking?.erase()
        // Not while the dialog is up: nothing runs then, and the file that lands is still to be checked.
        if step != .choosingPlace { eraseKey() }
    }

    // MARK: Leaving

    /// A typed password, or a vault being created, with its key: what a lock must drop.
    var holdsSecret: Bool { !password.isEmpty || !confirmation.isEmpty || keyInMaking != nil }

    /// The app left the screen, or the sheet closed: nothing typed stays.
    func clearFields() {
        password = ""
        confirmation = ""
        wasSeen = false
        generatedBits = nil
        emptyPasswordQuestion = nil
    }

    /// The app leaves the screen: nothing typed stays (docs/DECISIONS.md `vault.typed_passwords`). An encryption that still waits
    /// for its key file has the password: it is stopped. Once the key is made it goes on.
    func leave() {
        clearFields()
        if passwordInMaking?.isErased == false { stop() }
    }

    /// The app locks: the key goes with the typed passwords, at once, and what runs is stopped. A file already in its place stays
    /// there; the sheet says that it was not checked.
    func lock() {
        clearFields()
        prepared = nil
        eraseKey()
        stop()
    }
}
