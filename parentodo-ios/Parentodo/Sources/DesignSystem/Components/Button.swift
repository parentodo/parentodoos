import SwiftUI

// MARK: - DSButton
//
// Phase 10b basic component. JSON spec: design-systems/parentodo-v10a/components/button.json.
//
// Variants:
//   .filled   — primary action; solid `interactive.primary.{state}.color` bg
//               with content.onPrimary label. Replaces the bottom "Save" half
//               of the existing DualBottomButtons pair.
//   .outlined — secondary action; transparent bg with `border.default.default`
//               border. Replaces the bottom "Cancel" half.
//
// Sizes:
//   .sm — DSRadius.controlSm + paddingX/Y.sm + label.sm
//   .md — DSRadius.controlMd + paddingX/Y.md + label.md  (default)
//   .lg — DSRadius.controlLg + paddingX/Y.lg + label.lg
//
// Elevation (button.json `container.elevation = elevation.surface.raised`)
// is omitted in v0.1.0 — Phase 9 iOS export does not emit elevation tokens
// (Variables unsupported). When DSElevation lands, wire it back here.
//
public struct DSButton: View {
    public enum Variant: Sendable { case filled, outlined }
    public enum Size: Sendable { case sm, md, lg }

    public let title: String
    public let variant: Variant
    public let size: Size
    public let isDisabled: Bool
    public let isFullWidth: Bool
    public let action: () -> Void

    public init(
        _ title: String,
        variant: Variant = .filled,
        size: Size = .md,
        isDisabled: Bool = false,
        isFullWidth: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.variant = variant
        self.size = size
        self.isDisabled = isDisabled
        self.isFullWidth = isFullWidth
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(title)
                .font(fontConfig.swiftUIFont)
                .padding(.horizontal, paddingX)
                .padding(.vertical, paddingY)
                .frame(maxWidth: isFullWidth ? .infinity : nil)
        }
        .buttonStyle(DSButtonStyle(
            variant: variant,
            cornerRadius: cornerRadius,
            isDisabled: isDisabled
        ))
        .disabled(isDisabled)
        .accessibilityLabel(title)
    }

    private var paddingX: CGFloat {
        switch size {
        case .sm: return DSSpacing.componentPaddingXSm
        case .md: return DSSpacing.componentPaddingXMd
        case .lg: return DSSpacing.componentPaddingXLg
        }
    }

    private var paddingY: CGFloat {
        switch size {
        case .sm: return DSSpacing.componentPaddingYSm
        case .md: return DSSpacing.componentPaddingYMd
        case .lg: return DSSpacing.componentPaddingYLg
        }
    }

    private var cornerRadius: CGFloat {
        switch size {
        case .sm: return DSRadius.controlSm
        case .md: return DSRadius.controlMd
        case .lg: return DSRadius.controlLg
        }
    }

    private var fontConfig: DSFontConfig {
        switch size {
        case .sm: return DSFont.labelSm
        case .md: return DSFont.labelMd
        case .lg: return DSFont.labelLg
        }
    }
}

private struct DSButtonStyle: ButtonStyle {
    let variant: DSButton.Variant
    let cornerRadius: CGFloat
    let isDisabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return configuration.label
            .foregroundColor(labelColor(pressed: pressed))
            .background(shape.fill(backgroundColor(pressed: pressed)))
            .overlay(shape.strokeBorder(borderColor, lineWidth: 1))
            .contentShape(shape)
    }

    private func backgroundColor(pressed: Bool) -> Color {
        if variant == .outlined { return .clear }
        if isDisabled { return DSColor.interactivePrimaryDisabledColor }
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
