import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// The capsule chips are 24 tall at the default text size, as Figma draws them, and grow with
// Dynamic Type so large text stays inside the capsule.

@Suite("DS control scaling")
@MainActor
struct DSControlScalingTests {
    private nonisolated static let chips: [(name: String, kind: DSChip.Kind)] = [
        ("time", .time(time: "9:00")),
        ("time with date", .time(time: "9:00", date: "11/16", weekday: "月")),
        ("date", .date("11/16")),
        ("header", .header("すべて選択"))
    ]

    private func height(_ kind: DSChip.Kind, _ size: DynamicTypeSize) -> CGFloat {
        let chip = DSChip(kind, accessibilityIdentifier: "scaling-chip") {}
        return DSCapture.render(chip.environment(\.dynamicTypeSize, size)).layoutSize.height
    }

    @Test("a capsule chip is 24 tall at the default size", arguments: chips.map(\.name))
    func defaultHeight(_ name: String) throws {
        let kind = try #require(Self.chips.first { $0.name == name }?.kind)
        let measured = height(kind, .large)
        #expect(abs(measured - DSControlHeight.chip) <= DSCapture.layoutTolerance, "\(name) is \(measured) tall")
    }

    @Test("a capsule chip grows at an accessibility text size", arguments: chips.map(\.name))
    func accessibilityHeight(_ name: String) throws {
        let kind = try #require(Self.chips.first { $0.name == name }?.kind)
        let measured = height(kind, .accessibility3)
        #expect(measured > DSControlHeight.chip + 1, "\(name) is \(measured) tall at accessibility3")
    }
}
