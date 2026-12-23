// SPDX-License-Identifier: MPL-2.0
#if os(iOS)
import KDBXKit
import SwiftUI
import Testing
import UIKit
@testable import Kadbix

/// The length slider, rendered for real (#135, review round 1): every length stays reachable (with `ticks:`, UIKit's
/// `allowsTickValuesOnly` snapped every length to 11, 14 or 16), and VoiceOver reads the length with its level (#220).
@MainActor
@Suite("Generator length slider", .timeLimit(.minutes(1)))
struct GeneratorSliderTests {
    /// Bounds of the two long steps, together under the suite's one-minute limit, so that a slow runner fails here with
    /// a message naming the step, not on the limit (#262). They are checked between two main-thread calls: a runner
    /// stalled inside one call still ends on the limit.
    static let sliderWait = Duration.seconds(10)
    static let lengthsWait = Duration.seconds(40)

    /// Hosts the generator in a window of its own and waits (polled, given up after `sliderWait`) for its `UISlider`.
    static func slider(in window: UIWindow, model: GeneratorModel) async throws -> UISlider {
        window.rootViewController = UIHostingController(rootView: GeneratorView(model: model, purpose: .copy))
        window.isHidden = false
        let start = ContinuousClock.now
        var passes = 0
        while start.duration(to: .now) < sliderWait {
            window.layoutIfNeeded()
            passes += 1
            if let slider = find(in: window) { return slider }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("The generator never showed a UISlider: \(passes) layout passes in \(start.duration(to: .now))")
        throw CancellationError()
    }

    static func find(in view: UIView) -> UISlider? {
        if let slider = view as? UISlider { return slider }
        return view.subviews.lazy.compactMap(find(in:)).first
    }

    /// The slider position of a length, whatever scale SwiftUI gives the backing control.
    static func position(of length: Int, in slider: UISlider) -> Float {
        let range = RandomPasswordOptions.lengthRange
        let fraction = Float(length - range.lowerBound) / Float(range.upperBound - range.lowerBound)
        return slider.minimumValue + (slider.maximumValue - slider.minimumValue) * fraction
    }

    @Test("Every length is reachable: the default 20 shows as 20, and 32 and 128 can be chosen")
    func everyLengthReachable() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 1_400)
        defer { window.isHidden = true }
        let model = GeneratorModel(defaults: try GeneratorModelTests.defaults())
        #expect(model.random.length == 20)
        let slider = try await Self.slider(in: window, model: model)
        #expect(abs(slider.value - Self.position(of: 20, in: slider)) < 0.001, "the thumb must show 20, not a mark")
        let plain = try #require(slider as? LengthUISlider)
        #expect(plain.trackConfiguration == nil, "no UIKit ticks: they pull nearby lengths onto a mark")
        // The controls' tint (#221, #230): dark grey in light mode, the brand yellow in dark mode, whatever the window's.
        for style in [UIUserInterfaceStyle.light, .dark] {
            #expect(GeneratorDesignTests.rgb(plain.tintColor, style) == GeneratorDesignTests.rgb(ControlTint.uiColor, style))
        }
        #expect(GeneratorDesignTests.rgb(plain.tintColor, .light) == [0x3A, 0x3A, 0x3C, 255])
        #expect(GeneratorDesignTests.rgb(plain.tintColor, .dark) == [0xFF, 0xCB, 0x2E, 255])
        var unreachable: [Int] = []
        let start = ContinuousClock.now
        for length in RandomPasswordOptions.lengthRange.reversed() {
            let elapsed = start.duration(to: .now)
            guard elapsed < Self.lengthsWait else {
                Issue.record("Slow runner: \(elapsed) spent before length \(length) could be tried")
                break
            }
            slider.setValue(Self.position(of: length, in: slider), animated: false)
            slider.sendActions(for: .valueChanged)
            if model.random.length != length { unreachable.append(length) }
        }
        #expect(unreachable.isEmpty, "lengths the slider cannot take")
    }

    /// Hosts a generator with the standard options and returns its model and slider; the window stays up until the end.
    static func hosted(_ window: inout UIWindow?) async throws -> (GeneratorModel, UISlider) {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let host = UIWindow(windowScene: scene)
        host.frame = CGRect(x: 0, y: 0, width: 390, height: 1_400)
        window = host
        let model = GeneratorModel(defaults: try GeneratorModelTests.defaults())
        return (model, try await slider(in: host, model: model))
    }

    @Test("VoiceOver moves one length per swipe and reads the length with its level (#142 round 2, #220)")
    func voiceOverSteps() async throws {
        var window: UIWindow?
        defer { window?.isHidden = true }
        let (model, slider) = try await Self.hosted(&window)
        slider.accessibilityIncrement()
        #expect(model.random.length == 21)
        #expect(slider.accessibilityValue == model.lengthSummary(21, spoken: true))
        slider.accessibilityDecrement()
        #expect(model.random.length == 20)
        #expect(slider.accessibilityValue == model.lengthSummary(20, spoken: true))
        #expect(slider.accessibilityValue?.contains(String(localized: PasswordStrength.veryStrong.label)) == true)
        // Down to where the level changes: the value read right after the swipe already names the new level.
        model.random.length = 16
        window?.layoutIfNeeded()
        slider.accessibilityDecrement()
        #expect(model.random.length == 15)
        #expect(slider.accessibilityValue == model.lengthSummary(15, spoken: true))
        #expect(model.generated.strength == .strong, "the level read is the meter's: strong from 14 to 15 characters")
        model.random.length = RandomPasswordOptions.lengthRange.upperBound
        window?.layoutIfNeeded()
        slider.accessibilityIncrement()
        #expect(model.random.length == RandomPasswordOptions.lengthRange.upperBound, "clamped at the top")
    }

    @Test("A released thumb settles on the whole length the model holds")
    func releaseSettles() async throws {
        var window: UIWindow?
        defer { window?.isHidden = true }
        let (model, slider) = try await Self.hosted(&window)
        let between = (Self.position(of: 32, in: slider) + Self.position(of: 33, in: slider)) / 2 - 0.001
        slider.setValue(between, animated: false)
        slider.sendActions(for: .valueChanged)
        #expect(model.random.length == 32)
        #expect(slider.value == between, "a dragged thumb stays under the finger")
        slider.sendActions(for: .touchUpInside)
        let steps = Float(RandomPasswordOptions.lengthRange.count - 1)
        let along = (slider.value - slider.minimumValue) / (slider.maximumValue - slider.minimumValue) * steps
        #expect(abs(along - along.rounded()) < 0.0001, "the thumb sits on a whole length")
        #expect(Int(along.rounded()) + RandomPasswordOptions.lengthRange.lowerBound == model.random.length)
    }
}
#endif
