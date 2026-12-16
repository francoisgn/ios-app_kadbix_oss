// SPDX-License-Identifier: MPL-2.0
#if os(iOS)
import KDBXKit
import SwiftUI
import Testing
import UIKit
@testable import Kadbix

/// The length slider, rendered for real (#135, review round 1): its ANSSI marks must not turn it into a three-position
/// control. With `ticks:`, UIKit's `allowsTickValuesOnly` snapped every length to 11, 14 or 16.
@MainActor
@Suite("Generator length slider", .timeLimit(.minutes(1)))
struct GeneratorSliderTests {
    /// Hosts the generator in a window of its own and waits (polled, given up after 10 s) for its `UISlider`.
    static func slider(in window: UIWindow, model: GeneratorModel) async throws -> UISlider {
        window.rootViewController = UIHostingController(rootView: GeneratorView(model: model, purpose: .copy))
        window.isHidden = false
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline {
            window.layoutIfNeeded()
            if let slider = find(in: window) { return slider }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("The generator never showed a UISlider")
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
        let marked = try #require(slider as? MarkedUISlider)
        #expect(marked.trackConfiguration == nil, "no UIKit ticks: they pull nearby lengths onto a mark")
        #expect(marked.marks == model.lengthLandmarks)
        #expect(marked.recommended == model.veryStrongLength)
        // The controls' tint (#221, #230): dark grey in light mode, the brand yellow in dark mode, whatever the window's.
        for style in [UIUserInterfaceStyle.light, .dark] {
            #expect(GeneratorDesignTests.rgb(marked.tintColor, style) == GeneratorDesignTests.rgb(ControlTint.uiColor, style))
        }
        #expect(GeneratorDesignTests.rgb(marked.tintColor, .light) == [0x3A, 0x3A, 0x3C, 255])
        #expect(GeneratorDesignTests.rgb(marked.tintColor, .dark) == [0xFF, 0xCB, 0x2E, 255])
        marked.layoutIfNeeded()
        let track = marked.trackRect(forBounds: marked.bounds)
        let thumb = marked.thumbRect(forBounds: marked.bounds, trackRect: track, value: marked.value)
        let centres = marked.marks.map {
            marked.thumbRect(forBounds: marked.bounds, trackRect: track, value: marked.position(of: $0)).midX
        }
        // Each drawn mark sits at the thumb's centre for its landmark, under the thumb (never across it), inside the
        // slider, below the thumb in the view order; the recommended one is the tallest.
        #expect(marked.markViews.map(\.frame.midX) == centres)
        for mark in marked.markViews {
            #expect(mark.frame.minY >= thumb.maxY)
            #expect(marked.bounds.contains(mark.frame))
        }
        let order = marked.subviews.indices
        let markIndices = order.filter { marked.markViews.contains(marked.subviews[$0]) }
        #expect(markIndices.max() ?? -1 < order.filter { !markIndices.contains($0) }.min() ?? .max)
        let heights = marked.markViews.map(\.frame.height)
        #expect(heights.last == heights.max() && heights.first ?? 0 < heights.last ?? 0)
        var unreachable: [Int] = []
        for length in RandomPasswordOptions.lengthRange.reversed() {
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

    @Test("VoiceOver moves one length per swipe and reads the length (review round 2 of #142)")
    func voiceOverSteps() async throws {
        var window: UIWindow?
        defer { window?.isHidden = true }
        let (model, slider) = try await Self.hosted(&window)
        slider.accessibilityIncrement()
        #expect(model.random.length == 21)
        #expect(slider.accessibilityValue == 21.formatted())
        slider.accessibilityDecrement()
        #expect(model.random.length == 20)
        #expect(slider.accessibilityValue == 20.formatted())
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
