// SPDX-License-Identifier: MPL-2.0
import SwiftUI
import UniformTypeIdentifiers

/// The app's root: "My Vaults" (docs/DECISIONS.md ui.home), then the chosen vault's unlock and outline screens.
/// A vault joins the list once it opens; "Locate…" replaces a vault that moved by the file the user picks.
/// Shared view (ADR 0008): no iOS-only API outside `#if os(iOS)`.
struct RootView: View {
    @State private var vaults = VaultsModel()
    @State private var unlock = UnlockModel()
    @State private var path: [Route] = []
    @State private var isImporting = false
    /// The vault "Locate…" is replacing, while the picker is up and until the picked file opens.
    @State private var relocating: VaultRecord.ID?

    private enum Route: Hashable { case vault }

    var body: some View {
        NavigationStack(path: $path) {
            MyVaultsView(
                vaults: vaults,
                open: open,
                openNew: { relocating = nil; isImporting = true },
                locate: { relocating = $0.id; isImporting = true })
                .navigationDestination(for: Route.self) { _ in VaultScreen(model: unlock) }
        }
        // KDBX has no system UTType: any file (ADR 0004), the engine checks the signature.
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            unlock.choose(url)
            path = [.vault]
        }
        .onChange(of: unlock.phase) { _, phase in
            guard case .opened = phase, let url = unlock.fileURL, let id = try? vaults.recordOpened(url) else { return }
            if let old = relocating, old != id { vaults.remove(old) }
            relocating = nil
        }
        .onChange(of: path) { _, path in
            // Leaving a vault locks it: the outline holds no secret, but the unlocked state must not outlive the screen.
            if path.isEmpty { unlock.lock() }
        }
        .task { await vaults.checkAll() }
    }

    private func open(_ record: VaultRecord) {
        guard let url = vaults.url(for: record) else {
            relocating = record.id
            isImporting = true
            return
        }
        unlock.choose(url)
        path = [.vault]
    }
}

/// A chosen vault: unlock, then its outline; "Lock" returns to the unlock form.
struct VaultScreen: View {
    @Bindable var model: UnlockModel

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
        if case .opened(let outline) = model.phase, !outline.name.isEmpty { return outline.name }
        return model.fileURL?.deletingPathExtension().lastPathComponent ?? ""
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .noFile, .locked, .opening, .failed:
            UnlockView(model: model)
        case .opened(let outline):
            DatabaseOutlineView(outline: outline)
        }
    }
}

#Preview {
    RootView()
}
