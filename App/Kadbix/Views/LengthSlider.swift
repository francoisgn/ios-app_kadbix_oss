// SPDX-License-Identifier: MPL-2.0
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The generator's length slider: every whole length of `range` is reachable, by finger and by VoiceOver, which reads
/// `valueText` of the length (the length and its level, #220). Nothing is drawn along the track: the level is named
/// next to the length (owner decision « Niveau courant seul », docs/DECISIONS.md generator.length_level), and the slider
/// keeps the controls' tint, never a strength colour (#221). On iOS a UIKit slider: VoiceOver moves it one length per
/// swipe (UIKit's default moves 10 % of the track) and a released thumb settles on a whole length (#142); native ticks
/// would snap the thumb onto or near them on iOS 26 (measured on the simulator, review round 1 of #142).
struct LengthSlider: View {
    @Binding var length: Int
    let range: ClosedRange<Int>
    /// What VoiceOver reads for a length: computed for the length it is given, so a swipe reads the new length's level
    /// before the view is updated.
    let valueText: @MainActor (Int) -> String

    var body: some View {
        // Shared view (ADR 0008): the macOS app (M7) gets the SwiftUI slider.
        #if os(iOS)
        LengthSliderBridge(length: $length, range: range, valueText: valueText)
            .accessibilityLabel(Text("Length"))
            // Also in the environment, in case SwiftUI passes its tint down to the UIKit view (#221).
            .kadbixControlTint()
        #else
        Slider(value: Binding(get: { Double(length) }, set: { length = Int($0.rounded()) }),
               in: Double(range.lowerBound)...Double(range.upperBound), step: 1) { Text("Length") }
            .kadbixControlTint()
            .accessibilityValue(Text(verbatim: valueText(length)))
        #endif
    }
}

#if os(iOS)
/// The UIKit slider behind `LengthSlider`.
private struct LengthSliderBridge: UIViewRepresentable {
    @Binding var length: Int
    let range: ClosedRange<Int>
    let valueText: @MainActor (Int) -> String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> LengthUISlider {
        let slider = LengthUISlider(lengths: range)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return slider
    }

    func updateUIView(_ slider: LengthUISlider, context: Context) {
        context.coordinator.parent = self
        // Leaves a thumb being dragged where the finger is, unless the length it shows changed elsewhere.
        if slider.length != length { slider.length = length }
        slider.valueText = valueText
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: LengthSliderBridge

        init(_ parent: LengthSliderBridge) { self.parent = parent }

        @objc func changed(_ slider: LengthUISlider) {
            if slider.length != parent.length { parent.length = slider.length }
        }
    }
}

/// A slider over whole lengths (its value runs from 0 to 1 across `lengths`). VoiceOver moves it one length at a time
/// and reads `valueText` of the length; a released thumb settles on the whole length it shows.
final class LengthUISlider: UISlider {
    let lengths: ClosedRange<Int>

    /// What VoiceOver reads for a length; the bare length until the view sets it.
    var valueText: @MainActor (Int) -> String = { $0.formatted() }

    init(lengths: ClosedRange<Int>) {
        self.lengths = lengths
        super.init(frame: .zero)
        minimumValue = 0
        maximumValue = 1
        // The controls' tint for the fill, never a strength colour (#221, #230). Set on the UIKit view: it would
        // otherwise inherit the window's tint. A dynamic colour, so it follows light, dark and Increase Contrast.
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

    // VoiceOver: one length per swipe (UIKit's default moves 10 % of the track: 20, 32, 45…), the length and its level
    // as the value (« 24 caractères, Très fort », #220).

    override var accessibilityValue: String? {
        get { valueText(length) }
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
}
#endif
