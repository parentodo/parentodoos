import SwiftUI

// MARK: - DSChip
//
// Phase 10b basic component. JSON spec: design-systems/parentodo-v10a/components/chip.json.
//
// Variants:
//   .filled   — solid `interactive.primary.{state}.color` background.
//               Used when the chip is "selected" (drop-in replacement for the
//               existing `SelectableChip(isSelected: true)`).
//   .outlined — transparent background with `border.default.default.color` border.
//               Used when the chip is "unselected" (drop-in for `isSelected: false`).
//
// Sizes:
//   .sm — label.sm + paddingX/Y.sm   (default; matches existing chip rows)
//   .md — label.md + paddingX/Y.md
//
// State machine (Plan §556 spec → SwiftUI runtime):
//   default       → ButtonStyle base
//   pressed       → configuration.isPressed
//   disabled      → .disabled() modifier
//   hover / focus → not surfaced on iOS (touch-only)
//
public struct DSChip: View {
    public enum Variant: Sendable { case filled, outlined }
    public enum Size: Sendable { case sm, md }

    public let label: String
    public let variant: Variant
    public let size: Size
    public let isDisabled: Bool
    public let action: () -> Void

    public init(
        _ label: String,
        variant: Variant = .filled,
        size: Size = .sm,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) {
        self.label = label
        self.variant = variant
        self.size = size
        self.isDisabled = isDisabled
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(label)
                .font(fontConfig.swiftUIFont)
                .padding(.horizontal, paddingX)
                .padding(.vertical, paddingY)
                .frame(minHeight: 0)
        }
        .buttonStyle(DSChipButtonStyle(variant: variant, isDisabled: isDisabled))
        .disabled(isDisabled)
        .accessibilityLabel(label)
    }

    private var paddingX: CGFloat {
        switch size {
        case .sm: return DSSpacing.componentPaddingXSm
        case .md: return DSSpacing.componentPaddingXMd
        }
    }

    private var paddingY: CGFloat {
        switch size {
        case .sm: return DSSpacing.componentPaddingYSm
        case .md: return DSSpacing.componentPaddingYMd
        }
    }

    private var fontConfig: DSFontConfig {
        switch size {
        case .sm: return DSFont.labelSm
        case .md: return DSFont.labelMd
        }
    }
}

// Resolves background, label, and border colors per (variant, state) cell from
// chip.json. Outlined variants stay transparent; filled variants pull from the
// interactive.primary.{state} ramp.
private struct DSChipButtonStyle: ButtonStyle {
    let variant: DSChip.Variant
    let isDisabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return configuration.label
            .foregroundColor(labelColor(pressed: pressed))
            .background(Capsule().fill(backgroundColor(pressed: pressed)))
            .overlay(Capsule().strokeBorder(borderColor, lineWidth: 1))
            .contentShape(Capsule())
    }

    private func backgroundColor(pressed: Bool) -> Color {
        if isDisabled {
            return variant == .filled ? DSColor.interactivePrimaryDisabledColor : .clear
        }
        if variant == .outlined { return .clear }
        return pressed
            ? DSColor.interactivePrimaryPressedColor
            : DSColor.interactivePrimaryDefaultColor
    }

    private func labelColor(pressed: Bool) -> Color {
        if isDisabled { return DSColor.contentOnPrimaryDisabledColor }
        return pressed
            ? DSColor.contentOnPrimaryPressedColor
            : DSColor.contentOnPrimaryDefaultColor
    }

    private var borderColor: Color {
        variant == .outlined ? DSColor.borderDefaultDefaultColor : .clear
    }
}
