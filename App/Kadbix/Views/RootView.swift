// SPDX-License-Identifier: MPL-2.0
import KDBXKit
import SwiftUI
import UniformTypeIdentifiers

/// The app's root: "My Vaults" (docs/DECISIONS.md ui.home), then the chosen vault's unlock and outline screens. The
/// navigation rules live in `VaultSession`. Shared view (ADR 0008): no iOS-only API outside `#if os(iOS)`.
struct RootView: View {
    @State private var session: VaultSession
    private let launchWindows: LaunchWindows
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @State private var cover = PrivacyCoverWindow()
    @State private var grace = BackgroundGrace()
    #endif

    init(session: VaultSession = .app(), launchWindows: LaunchWindows = .shared) {
        _session = State(initialValue: session)
        self.launchWindows = launchWindows
    }

    var body: some View {
        @Bindable var session = session
        VaultStack(session: session, launchWindows: launchWindows)
            .fileImporter(isPresented: $session.isPickingFile, allowedContentTypes: session.pickedFileTypes) { result in
                if case .success(let url) = result { session.pickedFile(url) }
            }
            .task { await session.vaults.checkAll() }
            .modifier(OtherWindowAlert(window: session.window))
            .modifier(IdleLocking(session: session))
            // LOT-023: auto-lock and the app-switcher cover follow the scene's phase.
            .onChange(of: scenePhase) {
                session.scenePhaseChanged(scenePhase)
                #if os(iOS)
                cover.update(scenePhase)
                grace.apply(GraceRule.action(for: scenePhase, hasOpenVault: session.hasOpenVault))
                #endif
            }
            #if os(iOS)
            .background {
                WindowSceneReader {
                    cover.scene = $0
                    session.window.found($0)
                    // The scene may be found after the phase changed: apply the current phase now.
                    cover.update(scenePhase)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
                session.deviceLocked()
                grace.end()
            }
            #endif
    }
}

/// "My Vaults" and the vault's screens on it, with what follows the session's state; the tests host it as the app does.
struct VaultStack: View {
    @Bindable var session: VaultSession
    /// What's New and Languages, in the app; nil in a test of something else.
    var launchWindows: LaunchWindows?
    /// This window of the app, for `LaunchWindows`. Outside the stack's identity: a stack built again is the same window.
    @State private var windowID = UUID()
    @State private var refusalDropped = false

    var body: some View {
        NavigationStack(path: $session.path) {
            MyVaultsView(
                vaults: session.vaults,
                unlocked: session.unlockedRow,
                isOpenElsewhere: session.isOpenElsewhere,
                open: { record in Task { await session.open(record) } },
                openNew: session.openNew,
                createNew: session.createNew,
                locate: session.locate,
                lock: session.requestLock,
                remove: session.askToRemove,
                launch: launchWindows.map { windows in
                    .init(windows: windows, window: windowID, isHeld: { session.holdsLaunchWindows })
                })
                .modifier(VaultRemovalAlert(window: session.window, remove: session.remove))
                .navigationDestination(for: VaultSession.Route.self) { route in
                    switch route {
                    case .vault: VaultScreen(session: session)
                    case .entry(let id): EntryScreen(session: session, id: id)
                    }
                }
        }
        // Inside the stack's identity: SwiftUI closes a sheet whose stack is built again, and would forget the picker. The new
        // stack shows it again.
        .modifier(PlacesPresentation(places: session.places))
        .modifier(ImportPresentation(imports: session.imports))
        .id(session.stackID)
        .modifier(SaveFailureAlert(model: session.unlock))
        .sheet(item: $session.creation, onDismiss: session.creationClosed) { CreateVaultView(model: $0) }
        // On the stack, so that it shows whatever route was refused (docs/DECISIONS.md ui.vault_back).
        .alert("Changes Not Saved", isPresented: $session.leaveRefused.unless($refusalDropped)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(SaveMessage.leaveRefused(session.leaveRefusal))
        }
        .askAgain(while: session.leaveRefused, $refusalDropped)
        .onChange(of: session.unlock.phase) { session.unlockChanged() }
    }
}

/// An entry of the open vault. It reads the session in its own body, so an edit redraws it even when the outline
/// stays equal (`UnlockModel.revision`, review of #211): the detail never shows, or copies, an old value.
struct EntryScreen: View {
    let session: VaultSession
    let id: UUID

    var body: some View {
        let detail = session.entryDetail(id)
        let editable = session.canEditEntry(id)
        let edit: (() -> EntryEditorModel?)? = editable ? { session.entryEditor(id) } : nil
        let object = DatabaseObject.entry(id)
        let isRestorable = session.unlock.database?.canRestore(object) == true
        EntryDetailView(
            detail: detail, isLocked: !session.isOpened, edit: edit,
            place: PlaceActions(places: session.places, object: object, isRestorable: isRestorable))
            .safeAreaInset(edge: .bottom) {
                // A file that repeats this entry's UUID, or a group's above it: shown, never edited (review of #211).
                if detail != nil && !session.unlock.hasOwnIdentifier(id) {
                    Text("This entry, or a group above it, shares its identifier with another item: it cannot be edited here.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .padding()
                }
            }
    }
}

#if os(iOS)
/// Says why back is blocked when its edge swipe is tried. It moves nothing: hiding the back button already turns the
/// system's swipes off, from the edge and (iOS 26) from the content. The edge follows the reading direction.
private struct BlockedBackSwipe: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let attempted: () -> Void
    @Environment(\.layoutDirection) private var layoutDirection

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        UIScreenEdgePanGestureRecognizer()
    }

    func updateUIGestureRecognizer(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        recognizer.edges = layoutDirection == .rightToLeft ? .right : .left
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        if isEnabled, recognizer.state == .began { attempted() }
    }
}
#endif

/// A chosen vault: unlock, then its outline; "Lock" returns to the unlock form, back leaves it unlocked.
struct VaultScreen: View {
    @Bindable var session: VaultSession
    private var model: UnlockModel { session.unlock }
    @State private var askDropped = false
    @State private var width = CGFloat.infinity
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            // Asked once, after a vault first opens with its password (docs/DECISIONS.md security.biometrics).
            .alert(
                Text(offerTitle), isPresented: Binding(
                    get: { session.biometricOffer != nil }, set: { if !$0 { session.declineBiometricOffer() } }),
                presenting: session.biometricOffer
            ) { offer in
                Button(String(localized: "Use \(offer.kind.name)")) { session.acceptBiometricOffer() }
                Button("Not Now", role: .cancel) { session.declineBiometricOffer() }
            } message: { offer in
                Text("The password stays on this device, behind \(offer.kind.name). You can turn this off in My Vaults.")
            }
            .navigationTitle(model.title)
            // Unsaved changes: the system's back button, and its swipe with it, give way to a greyed one that says why
            // (docs/DECISIONS.md ui.vault_back). A disabled system button could not answer a tap.
            .navigationBarBackButtonHidden(session.blocksLeaving)
            #if os(iOS)
            .gesture(BlockedBackSwipe(isEnabled: session.blocksLeaving, attempted: session.refuseLeaving))
            #endif
            .toolbar {
                if session.blocksLeaving {
                    ToolbarItem(placement: .navigation) {
                        Button("Back", systemImage: KadbixSymbol.back.name, action: session.refuseLeaving)
                            .tint(.primary.opacity(0.3))
                            // Read by VoiceOver in place of "Back" (a toolbar button drops an accessibility value).
                            .accessibilityLabel(Text("Back, unavailable: changes not saved"))
                    }
                }
                if case .opened(let outline) = model.phase {
                    ToolbarItem(placement: .primaryAction) {
                        // A new entry in the vault's top group; a subgroup's is in its row's menu (LOT-040).
                        Button("New Entry", systemImage: KadbixSymbol.add.name) { session.newEntry(in: outline.id) }
                            .disabled(!model.isEditable(outline.id))
                    }
                    if hasRoomForImport {
                        ToolbarItem(placement: .primaryAction) {
                            // Off, its name says why: a toolbar button drops an accessibility value (#252).
                            Button("Import", systemImage: KadbixSymbol.importEntries.name, action: session.imports.start)
                                .disabled(session.imports.unavailable != nil)
                                .accessibilityLabel(Text(ImportMessage.button(session.imports.unavailable)))
                        }
                    }
                    // Only with something to save (docs/DECISIONS.md ui.save_button). A word, not a symbol: no symbol
                    // says "save" without also saying "download" or "import".
                    if model.hasUnsavedChanges {
                        ToolbarItem(placement: .primaryAction) {
                            if model.isSaving {
                                ProgressView().accessibilityLabel(Text("Saving…"))
                            } else {
                                Button("Save", action: session.startSave).keyboardShortcut("s")
                            }
                        }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        // Unsaved edits are lost on lock: asked first, never silently.
                        Button("Lock", systemImage: KadbixSymbol.lock.name, action: session.requestLock)
                        // Not a confirmation dialog: its popover hides Keep Editing, and at the largest text sizes UIKit lays it
                        // out for ever and the app crashes (iOS 27.3). An alert scrolls.
                        .alert(Text("Lock and discard your unsaved changes?"), isPresented: $session.confirmingLock.unless($askDropped)) {
                            Button("Discard Changes and Lock", role: .destructive) { session.discardAndLock() }
                            Button("Keep Editing", role: .cancel) {}
                        } message: {
                            Text(SaveMessage.beforeLock(saveCanWork: model.saveCanWork))
                        }
                        // The question would not be true during a save. Auto-lock and the device lock still lock.
                        .disabled(model.isSaving)
                    }
                }
            }
            .askAgain(while: session.confirmingLock, $askDropped)
            // A new entry or a group's editor; dropped by the session when the vault locks.
            .sheet(item: $session.editor) { editor in
                NavigationStack {
                    switch editor {
                    case .newEntry(let entry): EntryEditorView(model: entry, close: { session.editor = nil })
                    case .group(let group): GroupEditorView(model: group, close: { session.editor = nil })
                    }
                }
            }
    }

    private var hasRoomForImport: Bool {
        ImportButtonRoom.hasRoom(width: width, isLargeText: typeSize.isAccessibilitySize, showsSave: model.hasUnsavedChanges)
    }

    private var offerTitle: String {
        guard let kind = session.biometricOffer?.kind else { return "" }
        return String(localized: "Use \(kind.name) to unlock this vault next time?")
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .noFile, .locked, .opening, .failed:
            UnlockView(model: model, chooseKeyFile: session.chooseKeyFile, unlockWithBiometrics: { session.unlockWithBiometrics() })
        case .opened(let outline):
            DatabaseOutlineView(
                outline: outline, search: session.search, unsaved: unsaved, places: session.places,
                newEntry: { session.newEntry(in: $0) }, editGroup: { session.editGroup($0) },
                editTopGroup: session.editTopGroup,
                isEditable: { model.hasOwnIdentifier($0) })
        }
    }

    private var unsaved: UnsavedChanges? {
        guard model.hasUnsavedChanges else { return nil }
        return UnsavedChanges(
            isSaving: model.isSaving, canStop: model.canStopSaving, canBeSaved: model.canBeSaved,
            nextSaveWouldFail: model.nextSaveWouldFail, refusedForSize: model.refusedForSize, stop: model.stopSaving)
    }
}

#Preview {
    RootView()
}
