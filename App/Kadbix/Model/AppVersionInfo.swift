// SPDX-License-Identifier: MPL-2.0
import Foundation

/// The running build as Settings › About shows it (#198): the version and the build number read from the app's
/// Info.plist, and whether it is a development build. Keys: `CFBundleShortVersionString` and `CFBundleVersion`
/// (Apple, Information Property List: https://developer.apple.com/documentation/bundleresources/information-property-list).
/// A missing, empty or non-text value reads "—", never a crash.
struct AppVersionInfo: Equatable, Sendable {
    /// What a missing value reads.
    static let missing = "—"

    /// `CFBundleShortVersionString`, e.g. "1.0".
    let version: String
    /// `CFBundleVersion`, e.g. "42".
    let build: String
    /// Built with the Debug configuration: a local Xcode build, never a TestFlight or App Store one (both are archives,
    /// built with Release).
    let isDevelopmentBuild: Bool

    init(infoDictionary: [String: Any]?, isDevelopmentBuild: Bool) {
        version = Self.value(infoDictionary?["CFBundleShortVersionString"])
        build = Self.value(infoDictionary?["CFBundleVersion"])
        self.isDevelopmentBuild = isDevelopmentBuild
    }

    /// The app that runs.
    static var current: AppVersionInfo {
        AppVersionInfo(infoDictionary: Bundle.main.infoDictionary, isDevelopmentBuild: builtForDebug)
    }

    /// "Version 1.0 (42)", « Version 1.0 (42) ».
    var summary: String {
        String(localized: "Version \(version) (\(build))")
    }

    private static func value(_ raw: Any?) -> String {
        guard let text = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return missing
        }
        return text
    }

    #if DEBUG
    private static let builtForDebug = true
    #else
    private static let builtForDebug = false
    #endif
}
