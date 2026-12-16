// SPDX-License-Identifier: MPL-2.0
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The generator's length slider: every whole length of `range` is reachable, by finger and by VoiceOver, and only
/// `marks` are marked (the ANSSI landmarks, #135), `recommended` (very strong) more visibly. Native ticks cannot do both
/// on iOS 26 (measured on the simulator, review round 1 of #142): `Slider(…ticks:)` snaps to its marks only
/// (`allowsTickValuesOnly`), `Slider(…step:tick:)` marks every step, and a UIKit track configuration with
/// `allowsTickValuesOnly` off still pulls lengths up to 6 away onto a mark (5–10, 12, 13, 15, 17–22 unreachable). So the
/// marks are drawn under a plain slider, at the thumb's centre for each mark.
struct LengthSlider: View {
    @Binding var length: Int
    let range: ClosedRange<Int>
    let marks: [Int]
    let recommended: Int?

    var body: some View {
        // Shared view (ADR 0008): the macOS app (M7) gets the plain slider until it has marks of its own.
        #if os(iOS)
        MarkedSlider(length: $length, range: range, marks: marks, recommended: recommended)
            .accessibilityLabel(Text("Length"))
            // Also in the environment, in case SwiftUI passes its tint down to the UIKit view (#221).
            .kadbixControlTint()
        #else
        Slider(value: Binding(get: { Double(length) }, set: { length = Int($0.rounded()) }),
               in: Double(range.lowerBound)...Double(range.upperBound), step: 1) { Text("Length") }
            .kadbixControlTint()
        #endif
    }
}

#if os(iOS)
/// The UIKit slider behind `LengthSlider`.
private struct MarkedSlider: UIViewRepresentable {
    @Binding var length: Int
    let range: ClosedRange<Int>
    let marks: [Int]
    let recommended: Int?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MarkedUISlider {
        let slider = MarkedUISlider(lengths: range)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return slider
    }

    func updateUIView(_ slider: MarkedUISlider, context: Context) {
        context.coordinator.parent = self
        // Leaves a thumb being dragged where the finger is, unless the length it shows changed elsewhere.
        if slider.length != length { slider.length = length }
        slider.marks = marks
        slider.recommended = recommended
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: MarkedSlider

        init(_ parent: MarkedSlider) { self.parent = parent }

        @objc func changed(_ slider: MarkedUISlider) {
            if slider.length != parent.length { parent.length = slider.length }
        }
    }
}

/// A slider over whole lengths (its value runs from 0 to 1 across `lengths`) that draws small marks under the thumb's
/// path, each centred where the thumb sits at that length. VoiceOver moves it one length at a time and reads the length;
/// a released thumb settles on the whole length it shows.
final class MarkedUISlider: UISlider {
    let lengths: ClosedRange<Int>

    /// The marked lengths.
    var marks: [Int] = [] {
        didSet { if marks != oldValue { setNeedsLayout() } }
    }

    /// The recommended mark, drawn taller, wider and in the slider's tint (shape, not colour alone).
    var recommended: Int? {
        didSet { if recommended != oldValue { setNeedsLayout() } }
    }

    private(set) var markViews: [UIView] = []

    private static let markGap: CGFloat = 3
    private static let markHeight: CGFloat = 6
    private static let recommendedHeight: CGFloat = 10

    init(lengths: ClosedRange<Int>) {
        self.lengths = lengths
        super.init(frame: .zero)
        minimumValue = 0
        maximumValue = 1
        // The controls' tint for the fill (and the recommended mark), never a strength colour (#221, #230). Set on the
        // UIKit view: it would otherwise inherit the window's tint. A dynamic colour, so it follows light, dark and
        // Increase Contrast.
        tintColor = ControlTint.uiColor
        addTarget(self, action: #selector(settle), for: [.touchUpInside, .touchUpOutside, .touchCancel])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The whole length the thumb shows; setting it puts the thumb exactly on that length.
    var length: Int {
        get { lengths.lowerBound + Int((value * Float(span)).rounded()) }
        set { value = position(of: newValue) }
    }

    /// Where the thumb sits for a length, from 0 to 1.
    func position(of length: Int) -> Float {
        Float(min(max(length, lengths.lowerBound), lengths.upperBound) - lengths.lowerBound) / Float(span)
    }

    private var span: Int { lengths.upperBound - lengths.lowerBound }

    @objc private func settle() { setValue(position(of: length), animated: true) }

    // VoiceOver: one length per swipe (UIKit's default moves 10 % of the track: 20, 32, 45…), the length as the value.

    override var accessibilityValue: String? {
        get { length.formatted() }
        set { _ = newValue }
    }

    override func accessibilityIncrement() { step(by: 1) }

    override func accessibilityDecrement() { step(by: -1) }

    private func step(by delta: Int) {
        let next = min(max(length + delta, lengths.lowerBound), lengths.upperBound)
        guard next != length else { return }
        length = next
        sendActions(for: .valueChanged)
    }

    // Marks: under the thumb's path, never across the thumb.

    override var intrinsicContentSize: CGSize {
        var size = super.intrinsicContentSize
        // Symmetric, so that the track stays centred: the marks need this much under the thumb.
        size.height += 2 * (Self.markGap + Self.recommendedHeight)
        return size
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        while markViews.count < marks.count {
            let mark = UIView()
            mark.isUserInteractionEnabled = false
            insertSubview(mark, at: 0)
            markViews.append(mark)
        }
        while markViews.count > marks.count { markViews.removeLast().removeFromSuperview() }
        let track = trackRect(forBounds: bounds)
        let thumbBottom = thumbRect(forBounds: bounds, trackRect: track, value: value).maxY
        for (mark, length) in zip(markViews, marks) {
            let isRecommended = length == recommended
            let centre = thumbRect(forBounds: bounds, trackRect: track, value: position(of: length)).midX
            let width: CGFloat = isRecommended ? 3 : 2
            mark.frame = CGRect(x: centre - width / 2, y: thumbBottom + Self.markGap, width: width,
                                height: isRecommended ? Self.recommendedHeight : Self.markHeight)
            mark.layer.cornerRadius = width / 2
            mark.backgroundColor = isRecommended ? tintColor : .secondaryLabel
        }
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        setNeedsLayout()
    }
}
#endif
