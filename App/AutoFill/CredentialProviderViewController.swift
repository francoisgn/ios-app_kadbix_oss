// SPDX-License-Identifier: MPL-2.0
import AuthenticationServices

/// AutoFill credential provider (placeholder, LOT-020): built with the app and left out of it (docs/DECISIONS.md
/// app.autofill_beta); it offers no credential yet and cancels every request. The AutoFill lots replace it (docs/LOTS.md, M4).
final class CredentialProviderViewController: ASCredentialProviderViewController {
    override func prepareCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        cancel()
    }

    override func prepareInterfaceToProvideCredential(for credentialRequest: any ASCredentialRequest) {
        cancel()
    }

    private func cancel() {
        extensionContext.cancelRequest(withError: ASExtensionError(.userCanceled))
    }
}
