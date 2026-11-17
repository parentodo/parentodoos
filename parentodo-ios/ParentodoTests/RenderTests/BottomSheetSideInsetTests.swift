import SwiftUI
import Testing
import UIKit
@testable import Parentodo

/// A bottom sheet spans the display. When a side system bar insets one side only (iPhone Duo), the
/// sheet's content and action bar stay centred on the sheet and clear of the bar on both sides.
@Suite("Bottom sheet side inset")
@MainActor
struct BottomSheetSideInsetTests {
    private static let marker = UIColor(red: 1, green: 0, blue: 0, alpha: 1)

    struct Case: Sendable {
        let name: String
        let width: CGFloat
        let safeArea: UIEdgeInsets
    }

    nonisolated static let cases: [Case] = [
        Case(name: "402pt", width: 402, safeArea: .zero),
        Case(name: "Duo right column", width: 466, safeArea: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 84)),
        Case(name: "Duo left column", width: 466, safeArea: UIEdgeInsets(top: 0, left: 60, bottom: 0, right: 0))
    ]

    @Test("sheet content is centred on the sheet and clears the side bar", arguments: cases.indices)
    func contentCentredOnSheet(index: Int) throws {
        let testCase = Self.cases[index]
        let sheet = DSBottomSheet {
            Color(Self.marker).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .dsFelt(.off)
        let render = LayoutRender.make(
            sheet,
            size: CGSize(width: testCase.width, height: 300),
            safeArea: testCase.safeArea
        )
        let span = try #require(MarkerSpan.measure(render.image, color: Self.marker))
        let clearance = max(testCase.safeArea.left, testCase.safeArea.right)
        let left = span.minX
        let right = testCase.width - span.maxX
        #expect(abs(left - right) <= 1, "\(testCase.name): content margins \(left) / \(right) are not symmetric")
        #expect(
            left >= clearance - 1,
            "\(testCase.name): content \(left) from the edge overlaps the \(clearance)pt bar"
        )
    }
}
