// SPDX-License-Identifier: MPL-2.0
import Foundation
#if os(iOS)
import UIKit
#endif

/// How to write to the developer (#304).
enum Contact {
    static let address = "kadbix@francois-g.com"

    /// A new message (RFC 6068) whose subject names the app's version. No body, and nothing about a vault.
    static func mail(version: AppVersionInfo) -> URL {
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = address
        parts.queryItems = [URLQueryItem(name: "subject", value: "Kadbix \(version.version) (\(version.build))")]
        guard let url = parts.url else { preconditionFailure("invalid contact address") }
        return url
    }

    /// Copies a public address or link; it is no secret, so it stays in the clipboard (secrets: `SecurePasteboard`).
    @MainActor
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #endif
    }
}
