import SwiftUI

// Spec §6.1 "변형과 상태" as one pure function. The decisions live in what each state
// transform may touch:
//
// - D-29, D-35: `pressed` keeps the resting label ink and replaces only the fill and the line.
// - D-25: disabled pink is its own paint (fill.primary.disabled, ink.secondary, full opacity).
//   Every other variant dims its resting paint to `DSOpacity.disabled`.
// - D-01: the pink label is ink.onPrimary, never white.
//
// `DSButtonPaint`'s init is fileprivate, so no other file can make a paint.

struct DSButtonPaint: Equatable {
    let fill: Color?
    let label: DSInk
    /// A straight line drawn when there is no fill (pink outline).
    let line: DSSurface.Edge?
    let opacity: Double

    fileprivate init(fill: Color?, label: DSInk, line: DSSurface.Edge? = nil, opacity: Double = 1) {
        self.fill = fill
        self.label = label
        self.line = line
        self.opacity = opacity
    }

    fileprivate func pressed(fill: Color?, line: DSSurface.Edge?) -> Self {
        Self(fill: fill, label: label, line: line, opacity: opacity)
    }

    fileprivate var dimmed: Self {
        Self(fill: fill, label: label, line: line, opacity: DSOpacity.disabled)
    }
}

enum DSButtonPalette {
    static func paint(_ variant: DSButton.Variant, _ state: DSControlState) -> DSButtonPaint {
        let rest = resting(variant)
        switch state {
        case .normal: return rest
        case .pressed: return rest.pressed(fill: pressedFill(variant), line: pressedLine(variant))
        case .disabled: return variant == .pink ? pinkDisabled : rest.dimmed
        }
    }

    private static let pinkDisabled = DSButtonPaint(fill: DSColor.fillPrimaryDisabled, label: .secondary)

    private static func resting(_ variant: DSButton.Variant) -> DSButtonPaint {
        switch variant {
        case .pink: DSButtonPaint(fill: DSColor.fillPrimary, label: .onPrimary)
        case .pinkLight: DSButtonPaint(fill: DSColor.fillMutedWarm, label: .accent)
        case .pinkOutline:
            DSButtonPaint(
                fill: nil, label: .accent, line: .line(color: DSColor.fillPrimary, width: DSLineWidth.emphasis)
            )
        case .pinkText: DSButtonPaint(fill: nil, label: .accent)
        case .grey: DSButtonPaint(fill: DSColor.fillMuted, label: .body)
        case .greyHeading: DSButtonPaint(fill: DSColor.fillMuted, label: .heading)
        case .greyQuiet: DSButtonPaint(fill: DSColor.fillMuted, label: .secondary)
        case .greyAccent: DSButtonPaint(fill: DSColor.fillMuted, label: .accent)
        case .greyText: DSButtonPaint(fill: nil, label: .secondary)
        }
    }

    private static func pressedFill(_ variant: DSButton.Variant) -> Color? {
        switch variant {
        case .pink: DSColor.fillPrimaryPressed
        case .pinkOutline: nil
        case .pinkLight, .pinkText, .grey, .greyHeading, .greyQuiet, .greyAccent, .greyText:
            DSColor.fillMutedWarmPressed
        }
    }

    private static func pressedLine(_ variant: DSButton.Variant) -> DSSurface.Edge? {
        switch variant {
        // The spec's pressed line is #F46969. The nearest role is fill.primary.pressed, #F36969.
        case .pinkOutline: .line(color: DSColor.fillPrimaryPressed, width: DSLineWidth.emphasis)
        case .pink, .pinkLight, .pinkText, .grey, .greyHeading, .greyQuiet, .greyAccent, .greyText: nil
        }
    }
}
