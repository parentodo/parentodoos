import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Renders every catalog specimen. The catalog is built from the components' own enums, so a
// new variant, state or size is rendered, measured and exported here with no edit.

// Serialized: the cases share the main actor, and the test plan's 60s allowance runs per case
// from launch. Launched together, the later cases spent the allowance waiting in the queue.
@MainActor
private final class PaintedSurfaces {
    var surfaces: [DSSurface] = []
}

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

    // D-28: layout is the node size with or without felt. A specimen that paints no felt recipe keeps
    // its pixels. One whose felt shows on the white capture ground (a shadow, or an edge that is not
    // the ground color) changes them. White felt on the white ground is claimed neither way: it
    // differs from the plain painter only by antialiasing at the node edge.
    @Test("the felt switch keeps layout and changes pixels only where felt shows", arguments: DSCatalog.all)
    func feltSwitch(_ specimen: DSSpecimen) throws {
        let painted = PaintedSurfaces()
        let view = specimen.make().environment(\.dsSurfaceProbe) { painted.surfaces.append($0) }
        let plain = DSCapture.render(view, felt: .off)
        let felted = DSCapture.render(view, felt: .on)
        #expect(plain.layoutSize == felted.layoutSize, "\(specimen.id) keeps its layout size")
        let felts = painted.surfaces.compactMap(\.felt)
        let identical = try #require(plain.pixels).isIdentical(to: try #require(felted.pixels))
        if felts.isEmpty {
            #expect(identical, "\(specimen.id) paints no felt recipe and keeps its pixels")
        } else if felts.contains(where: { $0.shadow != nil || DSRGB($0.edge) != Self.ground }) {
            #expect(!identical, "\(specimen.id) draws its felt")
        }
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
        let plain = DSCapture.render(DSCatalogSheet(component: component), felt: .off)
        try DSCapture.export(plain, as: "off/\(component.rawValue)")
    }
}
