// SPDX-License-Identifier: MPL-2.0
import SwiftUI
import UniformTypeIdentifiers

/// The app's root: "My Vaults" (docs/DECISIONS.md ui.home), then the chosen vault's unlock and outline screens. The
/// navigation rules live in `VaultSession`. Shared view (ADR 0008): no iOS-only API outside `#if os(iOS)`.
struct RootView: View {
    @State private var session = VaultSession(vaults: VaultsModel(), unlock: UnlockModel())
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @State private var cover = PrivacyCoverWindow()
    @State private var grace = BackgroundGrace()
    #endif

    var body: some View {
        @Bindable var session = session
        NavigationStack(path: $session.path) {
            MyVaultsView(
                vaults: session.vaults,
                open: { record in Task { await session.open(record) } },
                openNew: session.openNew,
                locate: session.locate)
                .navigationDestination(for: VaultSession.Route.self) { _ in
                    VaultScreen(model: session.unlock, chooseKeyFile: session.chooseKeyFile)
                }
        }
        // KDBX has no system UTType: any file (ADR 0004), the engine checks the signature.
        .fileImporter(isPresented: $session.isImporting, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result { session.picked(url) }
        }
        .onChange(of: session.unlock.phase) { session.unlockChanged() }
        .task { await session.vaults.checkAll() }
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

/// A chosen vault: unlock, then its outline; "Lock" returns to the unlock form.
struct VaultScreen: View {
    @Bindable var model: UnlockModel
    let chooseKeyFile: () -> Void

    var body: some View {
        content
            .navigationTitle(title)
            .toolbar {
                if case .opened = model.phase {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Lock", systemImage: KadbixSymbol.lock.name) { model.lock() }
                    }
                }
            }
    }

    private var title: String {
        if case .opened(let outline) = model.phase { return outline.title(fileURL: model.fileURL) }
        return model.fileURL?.deletingPathExtension().lastPathComponent ?? ""
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .noFile, .locked, .opening, .failed:
            UnlockView(model: model, chooseKeyFile: chooseKeyFile)
        case .opened(let outline):
            DatabaseOutlineView(outline: outline)
        }
    }
}

#Preview {
    RootView()
}
