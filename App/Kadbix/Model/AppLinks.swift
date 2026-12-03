// SPDX-License-Identifier: MPL-2.0
import Foundation

/// External links the app shows (about, privacy, support, source code). They all point to the owner's website and
/// never to GitHub: docs/DECISIONS.md `app.no_github` and `app.links_domain`. The site redirects where needed.
enum AppLinks {
    /// Base of every external link: change the domain or the prefix here, and only here.
    static let base = "https://francois-g.com/kadbix"

    /// The app's home page.
    static var home: URL { link("") }
    /// Privacy policy (App Store requirement): Kadbix collects no data.
    static var privacy: URL { link("/privacy") }
    /// Help and contact.
    static var support: URL { link("/support") }
    /// Where the source code is published (the website redirects to it).
    static var sourceCode: URL { link("/source") }

    /// Every link, for checks and for the about screen.
    static var all: [URL] { [home, privacy, support, sourceCode] }

    private static func link(_ path: String) -> URL {
        guard let url = URL(string: base + path) else {
            preconditionFailure("invalid app link: \(base + path)")
        }
        return url
    }
}
