import SwiftUI
import Testing
import UIKit
@testable import Parentodo

/// With a vertical tab bar (iPhone Duo, closed) the page margin is measured from the bar, which
/// sits `VerticalBarSafeArea.gap` beyond the safe-area edge. Without one the layout is unchanged.
@Suite("Vertical bar safe area")
@MainActor
struct VerticalBarSafeAreaTests {
    private static let marker = UIColor(red: 1, green: 0, blue: 0, alpha: 1)

    struct Case: Sendable {
        let name: String
        let width: CGFloat
        let safeArea: UIEdgeInsets
        let barEdge: HorizontalEdge?
        let expectedMinX: CGFloat
        let expectedMaxX: CGFloat
    }

    nonisolated static let cases: [Case] = {
        // HomeSectionCard side margin (17) plus the card's content inset (10).
        let inset = (DSComponentWidth.designFrame - DSComponentWidth.sectionCard) / 2 + DSSpacing.space10
        let gap = VerticalBarSafeArea.gap
        return [
            Case(name: "390pt bottom bar", width: 390, safeArea: .zero, barEdge: nil,
                 expectedMinX: inset, expectedMaxX: 390 - inset),
            Case(name: "430pt bottom bar", width: 430, safeArea: .zero, barEdge: nil,
                 expectedMinX: inset, expectedMaxX: 430 - inset),
            Case(name: "landscape island, no side bar", width: 852,
                 safeArea: UIEdgeInsets(top: 0, left: 59, bottom: 0, right: 59), barEdge: nil,
                 expectedMinX: 59 + inset, expectedMaxX: 852 - 59 - inset),
            Case(name: "Duo closed, bar trailing", width: 466,
                 safeArea: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 84), barEdge: .trailing,
                 expectedMinX: inset, expectedMaxX: 466 - (84 - gap) - inset),
            Case(name: "bar leading", width: 466,
                 safeArea: UIEdgeInsets(top: 0, left: 84, bottom: 0, right: 0), barEdge: .leading,
                 expectedMinX: (84 - gap) + inset, expectedMaxX: 466 - inset)
        ]
    }()

    @Test("content keeps the spec margin from the bar, or from the safe area without one", arguments: cases.indices)
    func contentEdges(index: Int) throws {
        let testCase = Self.cases[index]
        let page = HomeSectionCard {
            Color(Self.marker).frame(maxWidth: .infinity, minHeight: 40)
        }
        .dsFelt(.off)
        .modifier(VerticalBarInset(barEdge: testCase.barEdge))
        let image = Self.render(page, size: CGSize(width: testCase.width, height: 200), safeArea: testCase.safeArea)
        let span = try #require(MarkerSpan.measure(image, color: Self.marker))
        #expect(
            abs(span.minX - testCase.expectedMinX) <= 1,
            "\(testCase.name): content starts at \(span.minX), expected \(testCase.expectedMinX)"
        )
        #expect(
            abs(span.maxX - testCase.expectedMaxX) <= 1,
            "\(testCase.name): content ends at \(span.maxX), expected \(testCase.expectedMaxX)"
        )
    }

    /// The modifier reads the inherited safe area after the first layout, so this lays out twice.
    private static func render<V: View>(_ view: V, size: CGSize, safeArea: UIEdgeInsets) -> UIImage {
        let controller = UIHostingController(rootView: view)
        controller.view.bounds = CGRect(origin: .zero, size: size)
        controller.additionalSafeAreaInsets = safeArea
        let window = UIWindow(frame: controller.view.bounds)
        window.rootViewController = controller
        window.isHidden = false
        for _ in 0..<3 {
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let image = UIGraphicsImageRenderer(size: size).image { context in
            controller.view.layer.render(in: context.cgContext)
        }
        window.isHidden = true
        return image
    }
}
