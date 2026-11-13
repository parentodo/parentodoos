import SwiftUI

struct SettingDialogAction {
    enum Style { case primary, secondary, destructive }

    let title: String
    var style: Style = .primary
    let accessibilityIdentifier: String
    let handler: () -> Void
}

struct SettingDialogView: View {
    let title: String
    let message: String
    let actions: [SettingDialogAction]

    var body: some View {
        ZStack {
            Color.black.opacity(DialogMetrics.backdropOpacity)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            card
        }
    }

    private var card: some View {
        VStack(spacing: DialogMetrics.blockSpacing) {
            VStack(spacing: DialogMetrics.titleBodyGap) {
                Text(title)
                    .font(DSFont.headingSm.swiftUIFont)
                    .foregroundColor(.onboardingBodyText)
                    .multilineTextAlignment(.center)
                Text(message)
                    .font(DSFont.bodyMd.swiftUIFont)
                    .foregroundColor(.onboardingBodyText)
                    .multilineTextAlignment(.center)
            }
            actionButtons
        }
        .padding(.vertical, DialogMetrics.blockSpacing)
        .padding(.horizontal, DialogMetrics.horizontalInset)
        .frame(width: DialogMetrics.surfaceWidth)
        .background(
            RoundedRectangle(cornerRadius: DialogMetrics.surfaceCornerRadius, style: .continuous)
                .fill(Color.onboardingSurface)
        )
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    @ViewBuilder
    private var actionButtons: some View {
        if actions.count == 2, !actions.contains(where: { $0.style == .destructive }) {
            HStack(spacing: DialogMetrics.buttonGap) {
                ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                    dialogButton(action)
                        .frame(maxWidth: .infinity)
                        .frame(minWidth: DialogMetrics.buttonMinWidth)
                }
            }
        } else {
            VStack(spacing: DialogMetrics.buttonGap) {
                ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                    dialogButton(action)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func dialogButton(_ action: SettingDialogAction) -> some View {
        Button(action: action.handler) {
            Text(action.title)
                .font(DSFont.labelMd.swiftUIFont)
                .frame(maxWidth: .infinity)
                .frame(minHeight: DialogMetrics.buttonHeight)
        }
        .buttonStyle(DialogButtonStyle(style: action.style))
        .accessibilityLabel(action.title)
        .accessibilityIdentifier(action.accessibilityIdentifier)
    }
}

struct DialogButtonStyle: ButtonStyle {
    let style: SettingDialogAction.Style

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(labelColor)
            .background(
                RoundedRectangle(cornerRadius: DialogMetrics.buttonCornerRadius, style: .continuous)
                    .fill(backgroundColor)
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(RoundedRectangle(cornerRadius: DialogMetrics.buttonCornerRadius, style: .continuous))
    }

    private var backgroundColor: Color {
        .onboardingFillMuted
    }

    private var labelColor: Color {
        switch style {
        case .primary: return .onboardingPrimaryActionForeground
        case .secondary: return .onboardingBodyText
        case .destructive: return .onboardingError
        }
    }
}
