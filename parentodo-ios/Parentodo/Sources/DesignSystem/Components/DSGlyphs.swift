import SwiftUI

// Hand-drawn glyphs that more than one component draws: the 7x14 chevron of the back button
// and the status row, and the 20x20 disclosure triangle of the reschedule header. Strokes
// follow spec §5.3 and §6.11: 4pt, round, `ink.body`.

struct DSChevronGlyph: View {
    enum Direction: CaseIterable, Sendable {
        case leading, trailing
    }

    let direction: Direction

    var body: some View {
        DSChevronShape(direction: direction)
            .stroke(
                DSInk.body.color,
                style: StrokeStyle(lineWidth: DSLineWidth.glyph, lineCap: .round, lineJoin: .round)
            )
            .frame(width: DSGlyphSize.chevron.width, height: DSGlyphSize.chevron.height)
            .accessibilityHidden(true)
    }
}

private struct DSChevronShape: Shape {
    let direction: DSChevronGlyph.Direction

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let tip = direction == .leading ? rect.minX : rect.maxX
        let tail = direction == .leading ? rect.maxX : rect.minX
        path.move(to: CGPoint(x: tail, y: rect.minY))
        path.addLine(to: CGPoint(x: tip, y: rect.midY))
        path.addLine(to: CGPoint(x: tail, y: rect.maxY))
        return path
    }
}

/// §6.4 reschedule disclosure: a 20x20 triangle that points trailing when collapsed and down
/// when expanded.
struct DSDisclosureGlyph: View {
    let isExpanded: Bool

    var body: some View {
        DSTriangleShape()
            .fill(DSInk.body.color)
            .frame(width: DSGlyphSize.disclosure, height: DSGlyphSize.disclosure)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
            .animation(.snappy, value: isExpanded)
            .accessibilityHidden(true)
    }
}

private struct DSTriangleShape: Shape {
    private static let top = CGPoint(x: 0.28, y: 0.16)
    private static let tip = CGPoint(x: 0.84, y: 0.5)
    private static let bottom = CGPoint(x: 0.28, y: 0.84)

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (index, point) in [Self.top, Self.tip, Self.bottom].enumerated() {
            let mapped = CGPoint(x: rect.minX + rect.width * point.x, y: rect.minY + rect.height * point.y)
            if index == 0 { path.move(to: mapped) } else { path.addLine(to: mapped) }
        }
        path.closeSubpath()
        return path
    }
}
