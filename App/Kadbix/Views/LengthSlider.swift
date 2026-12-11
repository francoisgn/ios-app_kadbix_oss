// SPDX-License-Identifier: MPL-2.0
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The generator's length slider: every whole length of `range` is reachable, and only `marks` are marked (the ANSSI
/// landmarks, #135). Native ticks cannot do both on iOS 26 (measured on the simulator, review round 1 of #142):
/// `Slider(…ticks:)` snaps to its marks only (`allowsTickValuesOnly`), `Slider(…step:tick:)` marks every step, and a
/// UIKit track configuration with `allowsTickValuesOnly` off still pulls lengths up to 6 away onto a mark (5–10,
/// 12, 13, 15, 17–22 unreachable). So the marks are drawn under a plain slider, at the thumb's centre for each mark.
struct LengthSlider: View {
    @Binding var length: Int
    let range: ClosedRange<Int>
    let marks: [Int]

    var body: some View {
        #if os(iOS)
        MarkedSlider(length: $length, range: range, marks: marks)
            .accessibilityLabel(Text("Length"))
        #else
        Slider(value: Binding(get: { Double(length) }, set: { length = Int($0.rounded()) }),
               in: Double(range.lowerBound)...Double(range.upperBound), step: 1) { Text("Length") }
        #endif
    }
}

#if os(iOS)
/// The UIKit slider behind `LengthSlider`, from 0 to 1 (a fraction of the range).
private struct MarkedSlider: UIViewRepresentable {
    @Binding var length: Int
    let range: ClosedRange<Int>
    let marks: [Int]

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MarkedUISlider {
        let slider = MarkedUISlider()
        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.released(_:)),
                         for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return slider
    }

    func updateUIView(_ slider: MarkedUISlider, context: Context) {
        context.coordinator.parent = self
        // Leaves a thumb being dragged where the finger is, unless the length it shows changed elsewhere.
        if length(at: slider.value) != length { slider.value = position(of: length) }
        slider.marks = marks.map(position(of:))
        slider.accessibilityValue = length.formatted()
    }

    func position(of length: Int) -> Float {
        Float(min(max(length, range.lowerBound), range.upperBound) - range.lowerBound)
            / Float(range.upperBound - range.lowerBound)
    }

    func length(at position: Float) -> Int {
        range.lowerBound + Int((position * Float(range.upperBound - range.lowerBound)).rounded())
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: MarkedSlider

        init(_ parent: MarkedSlider) { self.parent = parent }

        @objc func changed(_ slider: UISlider) {
            let length = parent.length(at: slider.value)
            if length != parent.length { parent.length = length }
        }

        /// The thumb settles on the whole length it shows.
        @objc func released(_ slider: UISlider) {
            slider.setValue(parent.position(of: parent.length), animated: true)
        }
    }
}

/// A slider that draws small marks under its track, each centred where the thumb sits at that value.
final class MarkedUISlider: UISlider {
    /// The marked values, in the slider's own range.
    var marks: [Float] = [] {
        didSet { if marks != oldValue { setNeedsLayout() } }
    }

    private(set) var markViews: [UIView] = []

    override func layoutSubviews() {
        super.layoutSubviews()
        while markViews.count < marks.count {
            let mark = UIView()
            mark.backgroundColor = .secondaryLabel
            mark.layer.cornerRadius = 1
            mark.isUserInteractionEnabled = false
            addSubview(mark)
            markViews.append(mark)
        }
        while markViews.count > marks.count { markViews.removeLast().removeFromSuperview() }
        let track = trackRect(forBounds: bounds)
        for (mark, value) in zip(markViews, marks) {
            let thumb = thumbRect(forBounds: bounds, trackRect: track, value: value)
            mark.frame = CGRect(x: thumb.midX - 1, y: track.maxY + 4, width: 2, height: 6)
        }
    }
}
#endif
