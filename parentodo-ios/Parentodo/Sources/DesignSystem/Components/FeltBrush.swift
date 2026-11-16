import Foundation

// MARK: - Brush table
//
// The three Figma brushes (design-system-spec §2) differ only by these numbers. The rasterizer reads
// the profile and never switches on the brush.

struct FeltBrushProfile: Equatable, Sendable {
    /// Share of the brush width that is solid on each side of the node edge.
    var solidFraction: Double
    /// Share of the brush width where the grain ends on each side of the node edge.
    var outerFraction: Double
    /// Distance between scatter sample points along the edge, in points.
    var stepPt: Double
    var candidatesPerStep: Int
    var dotRadiusRange: ClosedRange<Double>
    /// Skews dot depth toward the solid edge (higher = hugs the edge).
    var depthExponent: Double
    /// Controls how fast the chance to keep a dot falls with depth.
    var keepExponent: Double
    /// Controls how fast a dot's opacity falls with depth.
    var fadeExponent: Double
    /// Sideways scatter of a dot along the edge, in points.
    var angularJitter: Double

    /// Opacity of a grain dot at `fraction` (0 at the solid edge, 1 at the outer limit).
    func grainOpacity(atDepth fraction: Double) -> Double {
        pow(1 - min(max(fraction, 0), 1), fadeExponent)
    }

    static func profile(for brush: FeltSurface.Brush) -> Self {
        switch brush {
        // Calibrated on the onboarding01 capsule pair and the main card (D-28). Spec gap 0.25.
        case .oi:
            Self(solidFraction: 1.0 / 6, outerFraction: 0.5, stepPt: 0.35, candidatesPerStep: 4,
                             dotRadiusRange: 0.2...0.5, depthExponent: 1.5, keepExponent: 1.0,
                             fadeExponent: 0.9, angularJitter: 0.7)
        // Uncalibrated first pass scaled from spec §2: gap 0.39, angularJitter 61.
        case .witchHouse:
            Self(solidFraction: 1.0 / 6, outerFraction: 0.5, stepPt: 0.55, candidatesPerStep: 4,
                             dotRadiusRange: 0.2...0.5, depthExponent: 1.5, keepExponent: 1.0,
                             fadeExponent: 0.9, angularJitter: 0.45)
        // Uncalibrated first pass scaled from spec §2: gap 0.37, angularJitter 180, sizeJitter 0.11.
        case .shoegaze:
            Self(solidFraction: 1.0 / 6, outerFraction: 0.5, stepPt: 0.52, candidatesPerStep: 4,
                             dotRadiusRange: 0.18...0.55, depthExponent: 1.5, keepExponent: 1.0,
                             fadeExponent: 0.9, angularJitter: 1.3)
        }
    }
}
