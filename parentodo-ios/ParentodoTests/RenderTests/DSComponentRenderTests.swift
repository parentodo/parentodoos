import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Renders every catalog specimen. The catalog is built from the components' own enums, so a
// new variant, state or size is rendered, measured and exported here with no edit.

// Serialized: the cases share the main actor, and the test plan's 60s allowance runs per case
// from launch. Launched together, the later cases spent the allowance waiting in the queue.
@Suite("DS component specimens", .serialized)
@MainActor
struct DSComponentRenderTests {
    private static let ground = DSRGB(hex: 0xFFFFFF)

    @Test("specimen draws ink at its node size", arguments: DSCatalog.all)
    func specimenRenders(_ specimen: DSSpecimen) throws {
        let rendered = DSCapture.render(specimen.make())
        let pixels = try #require(rendered.pixels)
        #expect(pixels.hasInk(on: Self.ground), "\(specimen.id) drew something")
        if let height = specimen.node.height {
            #expect(
                abs(rendered.layoutSize.height - height) <= DSCapture.layoutTolerance,
                "\(specimen.id) lays out \(rendered.layoutSize.height) tall, node is \(height)"
            )
        }
        if let width = specimen.node.width {
            #expect(
                abs(rendered.layoutSize.width - width) <= DSCapture.layoutTolerance,
                "\(specimen.id) lays out \(rendered.layoutSize.width) wide, node is \(width)"
            )
        }
        try DSCapture.export(rendered, as: "components/\(specimen.component.rawValue)/\(specimen.name)")
    }

    // Felt is not drawn yet, so `.on` must be a no-op. Wiring `.on` to `.feltSurface` is the
    // pending step 5 felt-wiring lane, and then the pixel half of this test goes and the layout
    // half stays (D-28: layout size is the node size).
    @Test("the felt switch changes neither layout nor pixels", arguments: DSCatalog.all)
    func feltSwitch(_ specimen: DSSpecimen) throws {
        let plain = DSCapture.render(specimen.make(), felt: .off)
        let felted = DSCapture.render(specimen.make(), felt: .on)
        #expect(plain.layoutSize == felted.layoutSize, "\(specimen.id) keeps its layout size")
        let felt = try #require(felted.pixels)
        #expect(try #require(plain.pixels).isIdentical(to: felt), "\(specimen.id) keeps its pixels")
    }

    @Test("catalog lists unique states and a live specimen", arguments: DSCatalog.Component.allCases)
    func catalogCoversComponent(_ component: DSCatalog.Component) {
        let specimens = DSCatalog.specimens(for: component)
        #expect(Set(specimens.map(\.name)).count == specimens.count, "\(component) state names are unique")
        #expect(specimens.contains { $0.rendering == .live }, "\(component) renders the real component, not only a face")
    }

    @Test("contact sheet renders", arguments: DSCatalog.Component.allCases)
    func contactSheet(_ component: DSCatalog.Component) throws {
        let rendered = DSCapture.render(DSCatalogSheet(component: component))
        #expect(try #require(rendered.pixels).hasInk(on: Self.ground))
        try DSCapture.export(rendered, as: "components/_sheets/\(component.rawValue)")
    }
}
