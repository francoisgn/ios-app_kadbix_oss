// SPDX-License-Identifier: MPL-2.0
#if os(iOS)
import SwiftUI
import UIKit
@testable import KDBXKit
@testable import Kadbix

/// Hosting helpers of the real-Form tests (#229), out of the suite's body.
@MainActor
extension GeneratorValueLayoutTests {
    /// The options of each mode at its shortest and longest: 8 and 128 characters; 3 and 20 words, with a separator
    /// and a digit.
    enum Options: CustomStringConvertible {
        case random(Int)
        case passphrase(Int)

        @MainActor func apply(to model: GeneratorModel) {
            switch self {
            case .random(let length):
                model.mode = .random
                model.random.length = length
            case .passphrase(let words):
                model.mode = .passphrase
                model.passphrase = PassphraseOptions(wordCount: words, separator: "-", includeDigit: true)
            }
        }

        /// Whether this short value fits under the AX5 cap whatever is drawn: 8 characters do; 3 random words can take
        /// 5 lines on a 375-point screen and scroll.
        var alwaysFitsUnderTheCap: Bool {
            switch self {
            case .random: true
            case .passphrase: false
            }
        }

        var description: String {
            switch self {
            case .random(let length): "\(length) characters"
            case .passphrase(let words): "\(words) words"
            }
        }
    }

    /// The `UIScrollView`s under a view, the view itself included.
    static func allScrollViews(in view: UIView) -> [UIScrollView] {
        let own: [UIScrollView] = if let scroll = view as? UIScrollView { [scroll] } else { [] }
        return own + view.subviews.flatMap { allScrollViews(in: $0) }
    }

    /// A scroll view of the hosted screen other than the form's own: its type, height, content height, and whether
    /// it sits in the value's row.
    struct InnerScroll: CustomStringConvertible {
        let type: String
        let height: CGFloat
        let content: CGFloat
        let inValueRow: Bool

        var description: String { "\(type) h=\(height) content=\(content)\(inValueRow ? " in the value row" : "")" }
    }

    /// What the hosted screen shows of the value: the value's row (`IndexPath(item: 0, section: 1)`: the type picker
    /// is section 0), every scroll view but the form's own (wherever it sits), the form's visible height (its bounds
    /// less its adjusted insets), the template's height at the row's full width (a lower bound of the uncapped room),
    /// the generated value's length and the types of every view in the value's cell, all after one more layout pass.
    /// Printed whole in every failing expectation.
    struct Scan: CustomStringConvertible {
        let row: CGFloat?
        let rowWidth: CGFloat?
        let cellOnScreen: Bool
        let inner: [InnerScroll]
        let visible: CGFloat
        let template: CGFloat
        let valueLength: Int
        let cellViews: [String]

        /// The scroll view in the value's row: the capped room.
        var room: InnerScroll? { inner.first { $0.inValueRow } }

        var description: String {
            "[row (1, 0) h=\(row.map { "\($0)" } ?? "none") w=\(rowWidth.map { "\($0)" } ?? "none"), "
                + "cell \(cellOnScreen ? "on screen" : "not on screen"), visible \(visible) (half \(visible / 2)), "
                + "template \(template), inner scroll views \(inner), "
                + "generated value \(valueLength) characters, cell views \(cellViews)]"
        }
    }

    /// Every view type under `view`, with its depth, in order.
    static func viewTypes(in view: UIView, depth: Int = 0) -> [String] {
        ["\(depth):\(String(describing: type(of: view)))"] + view.subviews.flatMap { viewTypes(in: $0, depth: depth + 1) }
    }

    static func scan(_ view: UIView, _ model: GeneratorModel, size: DynamicTypeSize) -> Scan {
        // One more layout pass, so that the scroll views' content sizes follow the last layout.
        view.window?.layoutIfNeeded()
        view.layoutIfNeeded()
        let collection = Self.collectionView(in: view)
        let index = IndexPath(item: 0, section: 1)
        let attributes = collection?.collectionViewLayout.layoutAttributesForItem(at: index)
        let cell = collection?.cellForItem(at: index)
        let inRow = Set(cell.map { Self.allScrollViews(in: $0).map(ObjectIdentifier.init) } ?? [])
        let inner = Self.allScrollViews(in: view).filter { $0 !== collection }.map {
            InnerScroll(type: String(describing: type(of: $0)), height: $0.frame.height, content: $0.contentSize.height,
                        inValueRow: inRow.contains(ObjectIdentifier($0)))
        }
        let insets = collection?.adjustedContentInset ?? .zero
        let visible = (collection?.bounds.height ?? 0) - insets.top - insets.bottom
        let width = attributes?.frame.width ?? view.bounds.width
        return Scan(
            row: attributes?.frame.height, rowWidth: attributes?.frame.width, cellOnScreen: cell != nil, inner: inner,
            visible: visible, template: Self.height(model.reservedValue, width: width, size: size),
            valueLength: model.generated.value.count, cellViews: cell.map { Self.viewTypes(in: $0) } ?? [])
    }
}
#endif
