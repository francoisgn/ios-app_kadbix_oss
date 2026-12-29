// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// #304: the message to the developer holds the app's version and nothing else.
@Suite("Contact")
struct ContactTests {
    @Test("The message goes to the public address, with the version as its subject and no body")
    func mail() throws {
        let version = AppVersionInfo(
            infoDictionary: ["CFBundleShortVersionString": "1.0 & é?", "CFBundleVersion": "42"], isDevelopmentBuild: false)
        let url = Contact.mail(version: version)
        #expect(url.scheme == "mailto")
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.path == "kadbix@francois-g.com")
        #expect(parts.queryItems == [URLQueryItem(name: "subject", value: "Kadbix 1.0 & é? (42)")])
        // RFC 6068: "&", "?" and spaces of a value are percent-encoded.
        #expect(url.absoluteString == "mailto:kadbix@francois-g.com?subject=Kadbix%201.0%20%26%20%C3%A9?%20(42)"
            || url.absoluteString == "mailto:kadbix@francois-g.com?subject=Kadbix%201.0%20%26%20%C3%A9%3F%20(42)")
    }
}
