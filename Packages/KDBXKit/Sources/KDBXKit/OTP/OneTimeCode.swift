// SPDX-License-Identifier: MPL-2.0
import Foundation

/// What an entry's screen shows of its one-time password (LOT-025 part 2, #34), whichever of the three conventions holds
/// it (`OTPConfiguration`): a TOTP code with its remaining time, or why there is none. A pure model: the date comes from
/// the caller, so the change of code is tested without waiting. The seed is never handed out, and neither it nor a code
/// appears in a description (AGENTS.md §3.8).
public struct OneTimeCode: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// The TOTP code valid at a date.
    public struct Current: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
        /// The code as it is typed and copied: digits only.
        public let digits: String
        /// The time step it belongs to (RFC 6238 §4.2): another step, another code.
        public let step: UInt64
        /// Whole seconds until the next code (1...period).
        public let secondsRemaining: Int
        /// The time step's length in seconds.
        public let period: Int

        /// The digits in two groups, easier to read and type: 3 + 3, 3 + 4 or 4 + 4.
        public var grouped: String {
            let head = digits.count / 2
            return "\(digits.prefix(head)) \(digits.dropFirst(head))"
        }

        /// The digits one by one, so that VoiceOver does not read a number of thousands.
        public var spoken: String { digits.map(String.init).joined(separator: " ") }

        /// The share of the period left, for the ring: 1 as the code appears, never 0 while it is valid.
        public var fractionRemaining: Double { Double(secondsRemaining) / Double(period) }

        public var description: String { "Current(step \(step), \(secondsRemaining) s of \(period))" }
        public var debugDescription: String { description }
        public var customMirror: Mirror {
            Mirror(self, children: ["step": step, "secondsRemaining": secondsRemaining, "period": period], displayStyle: .struct)
        }
    }

    /// What the row shows.
    public enum Display: Equatable, Sendable {
        /// The code and its remaining time.
        case code(Current)
        /// HOTP (RFC 4226): the next code moves the counter stored in the vault, which is an edit Kadbix does not make
        /// yet. No code rather than the stored counter's, which a site refuses once used.
        case counterBased
        /// The fields give no code, and why; never a code that would be wrong.
        case unavailable(OTPError)
    }

    private let source: Result<OTPConfiguration, OTPError>

    /// Reads `entry`; nil when it has no one-time password, so no row.
    public init?(_ entry: Entry) {
        do throws(OTPError) {
            guard let configuration = try OTPConfiguration(entry) else { return nil }
            source = .success(configuration)
        } catch {
            source = .failure(error)
        }
    }

    /// The row at `date`.
    public func display(at date: Date) -> Display {
        do throws(OTPError) {
            let configuration = try source.get()
            guard case .totp(let period) = configuration.kind else { return .counterBased }
            // The same whole second for the code and its countdown, so the two never disagree.
            guard let seconds = Int64(exactly: date.timeIntervalSince1970.rounded(.down)),
                  let step = OneTimePassword.timeStep(unixTime: seconds, period: period) else { throw .invalidTime }
            return .code(Current(
                digits: try configuration.code(unixTime: seconds), step: step,
                secondsRemaining: OneTimePassword.secondsRemaining(unixTime: seconds, period: period), period: period))
        } catch {
            return .unavailable(error)
        }
    }

    public var description: String {
        switch source {
        case .success(let configuration): "OneTimeCode(\(configuration))"
        case .failure(let error): "OneTimeCode(\(error))"
        }
    }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["source": description], displayStyle: .struct) }
}
