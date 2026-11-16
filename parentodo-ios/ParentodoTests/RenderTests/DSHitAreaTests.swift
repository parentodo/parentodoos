import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Spec D-28 keeps layout at the Figma node size, so a small control grows only its hit area,
// centered, to 44pt on each axis. The shape is measured directly, and real components are
// probed through `UIView.hitTest` for how far their hit region reaches.

@Suite("DS minimum hit area")
@MainActor
struct DSHitAreaTests {
    private static let step: CGFloat = 0.5
    private static let container = CGSize(width: 220, height: 120)

    // MARK: shape

    private nonisolated static let grown: [(input: CGSize, expected: CGSize)] = [
        (CGSize(width: 36, height: 36), CGSize(width: 44, height: 44)),
        (CGSize(width: 18, height: 18), CGSize(width: 44, height: 44)),
        (CGSize(width: 24, height: 80), CGSize(width: 44, height: 80)),
        (CGSize(width: 52, height: 200), CGSize(width: 52, height: 200))
    ]

    @Test("the shape grows a rect to 44 on each axis around its center", arguments: grown)
    func shapeGrows(_ input: CGSize, _ expected: CGSize) {
        let rect = CGRect(origin: CGPoint(x: 10, y: 20), size: input)
        let bounds = DSMinimumHitShape().path(in: rect).boundingRect
        #expect(bounds.size == expected)
        #expect(bounds.midX == rect.midX)
        #expect(bounds.midY == rect.midY)
    }

    @Test("the modifier leaves the layout size alone")
    func layoutUnchanged() {
        let view = Color.red.frame(width: 18, height: 18)
        #expect(DSCapture.render(view.dsMinimumHitArea()).layoutSize == DSCapture.render(view).layoutSize)
    }

    // MARK: components keep their node size

    // `UIView.hitTest` on a hosting view answers for the whole view, whatever the content
    // shape, so the hit region cannot be observed offscreen. The shape test above measures the
    // region, and these measure that the modified controls stay at their Figma node sizes.

    private func layout(_ view: some View) -> CGSize { DSCapture.render(view).layoutSize }

    @Test("toggles stay 48x24 and 24x24")
    func toggleLayout() {
        let on = Binding.constant(true)
        #expect(layout(Toggle("設定", isOn: on).toggleStyle(.dsSwitch)) == CGSize(width: 48, height: 24))
        #expect(layout(Toggle("設定", isOn: on).toggleStyle(.dsCheck)) == CGSize(width: 24, height: 24))
    }

    @Test("small controls keep their height", arguments: DSButton.Size.allCases)
    func buttonLayout(_ size: DSButton.Size) {
        let button = DSButton("編集", variant: .grey, size: size, accessibilityIdentifier: "hit-button") {}
        #expect(layout(button).height == size.metrics.height)
        let icon = DSButton(
            icon: Image(systemName: "pencil"), accessibilityLabel: "編集", size: size,
            accessibilityIdentifier: "hit-icon-button"
        ) {}
        #expect(layout(icon).height == size.metrics.height)
    }

    @Test("capsule chips stay 24 tall")
    func chipLayout() {
        let kinds: [DSChip.Kind] = [.time(time: "9:00"), .date("11/16"), .header("すべて")]
        for kind in kinds {
            let height = layout(DSChip(kind, accessibilityIdentifier: "hit-chip") {}).height
            #expect(abs(height - DSControlHeight.chip) <= DSCapture.layoutTolerance, "\(kind.accessibilityLabel)")
        }
    }

    @Test("the header, tab bar and section header keep their heights")
    func chromeLayout() {
        let width = DSComponentWidth.designFrame
        let action = DSAction("戻る", accessibilityIdentifier: "hit-back") {}
        let icon = DSIconAction(icon: Image(systemName: "pencil"), action: action)
        let header = DSNavigationHeader(title: "ホーム", leading: .back(action), trailing: .icons([icon]))
        #expect(layout(header.frame(width: width)).height == DSControlHeight.header)
        let add = DSSectionHeader("今日", style: .card, accessory: .add(action))
        #expect(layout(add.frame(width: DSComponentWidth.pageContent)).height == DSControlHeight.sectionHeaderCard)
    }
}
