import SwiftUI
import Testing
@testable import Parentodo

// The control surface recipes of spec §6.8, §6.9 and §6.16, and the plain painter's uneven
// corner branch that the segment cells are the first to use.

@Suite("DS control surfaces")
@MainActor
struct DSControlSurfaceTests {
    private static let outline = DSSurface.Edge.feltOutline(color: DSColor.strokeControl, width: 4, plain: 1.5)

    @Test("an option chip is a filled felt selected and an outlined page unselected")
    func optionChip() {
        let selected = DSSurface.optionChip(isSelected: true)
        #expect(selected.shape == .rounded(20))
        #expect(selected.fill.map { DSRGB($0) } == DSRGB(hex: 0xFFAAAA))
        #expect(selected.edge == .felt(width: 4))
        let unselected = DSSurface.optionChip(isSelected: false)
        #expect(unselected.fill.map { DSRGB($0) } == DSRGB(hex: 0xFFFFFF))
        #expect(unselected.edge == Self.outline)
    }

    @Test("only the outer corners of the end cells are rounded")
    func segmentShapes() {
        let shapes = (0..<4).map { DSSurface.segmentCell(index: $0, count: 4, isSelected: false).shape }
        #expect(shapes == [
            .uneven(leading: 20, trailing: 0), .uneven(leading: 0, trailing: 0),
            .uneven(leading: 0, trailing: 0), .uneven(leading: 0, trailing: 20)
        ])
        #expect(DSSurface.segmentCell(index: 0, count: 1, isSelected: false).shape == .uneven(leading: 20, trailing: 20))
    }

    @Test("a segment cell is filled when selected and outlined when not")
    func segmentPaint() {
        let selected = DSSurface.segmentCell(index: 1, count: 3, isSelected: true)
        #expect(selected.fill.map { DSRGB($0) } == DSRGB(hex: 0xFFAAAA))
        #expect(selected.edge == .felt(width: 4))
        let other = DSSurface.segmentCell(index: 1, count: 3, isSelected: false)
        #expect(other.fill.map { DSRGB($0) } == DSRGB(hex: 0xFFFFFF))
        #expect(other.edge == Self.outline)
    }

    @Test("§6.16: the row has no fill, a #F7F7F7 outline, a 2pt focus line and a 2pt #C5031A error line")
    func fieldEdges() {
        for state in DSFieldState.allCases {
            let surface = DSSurface.field(state)
            #expect(surface.fill == nil, "\(state) has no fill")
            #expect(surface.shape == .rounded(20), "\(state) radius")
        }
        #expect(DSSurface.field(.idle).edge == Self.outline)
        #expect(DSSurface.field(.disabled).edge == Self.outline)
        guard case let .line(focus, focusWidth) = DSSurface.field(.focused).edge,
              case let .line(error, errorWidth) = DSSurface.field(.invalid).edge else {
            Issue.record("focus and error are straight lines")
            return
        }
        #expect(DSRGB(focus) == DSRGB(DSColor.strokeFocus))
        #expect(DSRGB(error) == DSRGB(hex: 0xC5031A))
        #expect(focusWidth == 2 && errorWidth == 2)
    }

    private func paint(_ surface: DSSurface) throws -> DSPixels {
        let rendered = DSCapture.render(Color.clear.frame(width: 80, height: 40).dsSurface(surface))
        return try #require(rendered.pixels)
    }

    @Test("the uneven painter rounds the outer corners and squares the inner ones")
    func unevenPainter() throws {
        let pink = DSRGB(hex: 0xFFAAAA)
        let white = DSRGB(hex: 0xFFFFFF)
        let first = try paint(.segmentCell(index: 0, count: 3, isSelected: true))
        #expect(first.color(at: CGPoint(x: 0.5, y: 0.5)).isClose(to: white), "leading corner is rounded off")
        #expect(first.color(at: CGPoint(x: 79.5, y: 0.5)).isClose(to: pink), "trailing corner is square")
        #expect(first.color(at: CGPoint(x: 0.5, y: 39.5)).isClose(to: white), "bottom leading corner is rounded off")
        let last = try paint(.segmentCell(index: 2, count: 3, isSelected: true))
        #expect(last.color(at: CGPoint(x: 0.5, y: 0.5)).isClose(to: pink), "leading corner is square")
        #expect(last.color(at: CGPoint(x: 79.5, y: 0.5)).isClose(to: white), "trailing corner is rounded off")
        let middle = try paint(.segmentCell(index: 1, count: 3, isSelected: true))
        #expect(middle.color(at: CGPoint(x: 0.5, y: 0.5)).isClose(to: pink))
        #expect(middle.color(at: CGPoint(x: 79.5, y: 39.5)).isClose(to: pink))
    }

    @Test("an unselected uneven cell strokes its outline inside the shape")
    func unevenOutline() throws {
        let cell = try paint(.segmentCell(index: 1, count: 3, isSelected: false))
        #expect(cell.color(at: CGPoint(x: 40, y: 1)).isClose(to: DSRGB(hex: 0xF7F7F7)))
        #expect(cell.color(at: CGPoint(x: 40, y: 20)).isClose(to: DSRGB(hex: 0xFFFFFF)))
    }
}
