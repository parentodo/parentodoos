import CoreGraphics
import Foundation

/// Corner radii in points, by physical corner.
struct FeltRadii {
    var topLeft: CGFloat
    var topRight: CGFloat
    var bottomRight: CGFloat
    var bottomLeft: CGFloat

    func grown(by amount: CGFloat) -> Self {
        Self(topLeft: max(topLeft + amount, 0), topRight: max(topRight + amount, 0),
              bottomRight: max(bottomRight + amount, 0), bottomLeft: max(bottomLeft + amount, 0))
    }
}

/// Rounded outlines with per-corner radii, and sample points along them.
enum FeltOutline {
    static func path(_ rect: CGRect, _ radii: FeltRadii) -> CGPath {
        let fit = min(1, rect.width / max(radii.topLeft + radii.topRight, 1),
                      rect.width / max(radii.bottomLeft + radii.bottomRight, 1),
                      rect.height / max(radii.topLeft + radii.bottomLeft, 1),
                      rect.height / max(radii.topRight + radii.bottomRight, 1))
        let tl = radii.topLeft * fit, tr = radii.topRight * fit
        let br = radii.bottomRight * fit, bl = radii.bottomLeft * fit
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX + tl, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY),
                    tangent2End: CGPoint(x: rect.maxX, y: rect.minY + tr), radius: tr)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.maxX - br, y: rect.maxY), radius: br)
        path.addLine(to: CGPoint(x: rect.minX + bl, y: rect.maxY))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.minX, y: rect.maxY - bl), radius: bl)
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY),
                    tangent2End: CGPoint(x: rect.minX + tl, y: rect.minY), radius: tl)
        path.closeSubpath()
        return path
    }

    /// Sample points along the outline with their outward normals.
    static func perimeter(of rect: CGRect, radii: FeltRadii, step: Double) -> [(CGPoint, CGVector)] {
        let step = CGFloat(step)
        var points: [(CGPoint, CGVector)] = []
        func line(_ from: CGPoint, _ to: CGPoint, _ normal: CGVector) {
            let length = hypot(to.x - from.x, to.y - from.y)
            guard length > 0 else { return }
            for i in 0..<Int(length / step) {
                let t = CGFloat(i) * step / length
                points.append((CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), normal))
            }
        }
        func arc(_ center: CGPoint, _ r: CGFloat, _ start: CGFloat) {
            let count = max(Int(r * .pi / 2 / step), 1)
            for i in 0..<count {
                let a = start + CGFloat(i) / CGFloat(count) * .pi / 2
                let n = CGVector(dx: cos(a), dy: sin(a))
                points.append((CGPoint(x: center.x + n.dx * r, y: center.y + n.dy * r), n))
            }
        }
        let tl = radii.topLeft, tr = radii.topRight, br = radii.bottomRight, bl = radii.bottomLeft
        let up = CGVector(dx: 0, dy: -1), right = CGVector(dx: 1, dy: 0)
        let down = CGVector(dx: 0, dy: 1), left = CGVector(dx: -1, dy: 0)
        line(CGPoint(x: rect.minX + tl, y: rect.minY), CGPoint(x: rect.maxX - tr, y: rect.minY), up)
        arc(CGPoint(x: rect.maxX - tr, y: rect.minY + tr), tr, -.pi / 2)
        line(CGPoint(x: rect.maxX, y: rect.minY + tr), CGPoint(x: rect.maxX, y: rect.maxY - br), right)
        arc(CGPoint(x: rect.maxX - br, y: rect.maxY - br), br, 0)
        line(CGPoint(x: rect.maxX - br, y: rect.maxY), CGPoint(x: rect.minX + bl, y: rect.maxY), down)
        arc(CGPoint(x: rect.minX + bl, y: rect.maxY - bl), bl, .pi / 2)
        line(CGPoint(x: rect.minX, y: rect.maxY - bl), CGPoint(x: rect.minX, y: rect.minY + tl), left)
        arc(CGPoint(x: rect.minX + tl, y: rect.minY + tl), tl, .pi)
        return points
    }
}
