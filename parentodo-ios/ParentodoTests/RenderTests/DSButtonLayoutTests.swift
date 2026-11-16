import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Spec §6.1 and §6.2 node sizes. The labels have the character counts of the spec's sample
// nodes (2 or 3 full-width characters), so the hug widths are the node widths.

@Suite("DS button node sizes")
@MainActor
struct DSButtonLayoutTests {
    struct Node: Sendable, CustomStringConvertible {
        enum Kind: Sendable { case text, icon, iconText }

        let size: DSButton.Size
        let kind: Kind
        let label: String
        let width: CGFloat
        let height: CGFloat

        var description: String { "\(size) \(kind) \(Int(width))x\(Int(height))" }
    }

    nonisolated static let nodes: [Node] = [
        Node(size: .medium, kind: .text, label: "ボタン", width: 80, height: 44),
        Node(size: .panel, kind: .text, label: "復元", width: 72, height: 48),
        Node(size: .small, kind: .text, label: "ボタン", width: 66, height: 32),
        Node(size: .row, kind: .text, label: "編集", width: 64, height: 40),
        Node(size: .large, kind: .icon, label: "", width: 52, height: 52),
        Node(size: .medium, kind: .icon, label: "", width: 44, height: 44),
        Node(size: .small, kind: .icon, label: "", width: 32, height: 32),
        Node(size: .large, kind: .iconText, label: "ボタン", width: 114, height: 52),
        Node(size: .medium, kind: .iconText, label: "ボタン", width: 106, height: 44),
        Node(size: .small, kind: .iconText, label: "ボタン", width: 90, height: 32)
    ]

    private func content(_ node: Node) -> DSButton.Content {
        switch node.kind {
        case .text: .text(node.label)
        case .icon: .icon(Image(systemName: "calendar"), accessibilityLabel: "日付")
        case .iconText: .iconText(Image(systemName: "plus"), node.label)
        }
    }

    @Test("a hug button lays out at its spec node size", arguments: nodes)
    func nodeSize(_ node: Node) {
        let face = DSButtonFace(content: content(node), variant: .pink, size: node.size, width: .hug, state: .normal)
        let size = DSCapture.render(face).layoutSize
        #expect(abs(size.width - node.width) <= DSCapture.layoutTolerance, "\(node) is \(size.width) wide")
        #expect(abs(size.height - node.height) <= DSCapture.layoutTolerance, "\(node) is \(size.height) tall")
    }

    // §6.1 L (dialog): 290 - 3 x 24 leaves two 109pt halves.
    @Test("two fill buttons split a 290pt dialog into 109pt halves")
    func dialogPair() throws {
        let pair = HStack(spacing: 24) {
            DSButton("いいえ", variant: .greyQuiet, width: .fill, accessibilityIdentifier: "no") {}
            DSButton("はい", width: .fill, accessibilityIdentifier: "yes") {}
        }
        .padding(.horizontal, 24)
        .frame(width: 290)
        let rendered = DSCapture.render(pair)
        #expect(rendered.layoutSize == CGSize(width: 290, height: 52))
        let pixels = try #require(rendered.pixels)
        let grey = DSRGB(hex: 0xF7F7F7)
        let pink = DSRGB(hex: 0xFFAAAA)
        let probes: [(x: CGFloat, color: DSRGB)] = [
            (24 + 8, grey), (24 + 109 - 8, grey), (24 + 109 + 12, DSRGB(hex: 0xFFFFFF)),
            (24 + 109 + 24 + 8, pink), (290 - 24 - 8, pink)
        ]
        for probe in probes {
            let color = pixels.color(at: CGPoint(x: probe.x, y: 26))
            #expect(color.isClose(to: probe.color), "x \(probe.x) is \(color)")
        }
    }
}
