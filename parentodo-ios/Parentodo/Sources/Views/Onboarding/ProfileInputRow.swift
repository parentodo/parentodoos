import SwiftUI

struct ProfileInputRow: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var errorMessage: String?
    var focus: FocusState<Bool>.Binding?
    var identifier: String?
    var onSubmit: (() -> Void)?

    init(
        placeholder: String,
        text: Binding<String> = .constant(""),
        label: String? = nil,
        errorMessage: String? = nil,
        focus: FocusState<Bool>.Binding? = nil,
        identifier: String? = nil,
        onSubmit: (() -> Void)? = nil
    ) {
        self.label = label ?? placeholder
        self.placeholder = placeholder
        self._text = text
        self.errorMessage = errorMessage
        self.focus = focus
        self.identifier = identifier
        self.onSubmit = onSubmit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.gapSm) {
            HStack(spacing: 2) {
                Text(label)
                    .font(.zenMaruMedium(15, relativeTo: .body))
                    .foregroundStyle(.primary)
                Text("*")
                    .font(.zenMaruMedium(15, relativeTo: .body))
                    .foregroundStyle(Color.onboardingError)
                    .accessibilityHidden(true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                "\(label), " + AppStrings.localized(
                    "onboarding.field.required",
                    defaultValue: "required"
                )
            )

            inputField
                .font(.zenMaruRegular(16, relativeTo: .body))
                .foregroundStyle(.primary)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .padding(.horizontal, DSSpacing.componentPaddingXSm)
                .frame(maxWidth: .infinity, minHeight: OnboardingLayout.controlMinHeight)
                .background(Color.onboardingSurfaceElevated)
                .overlay(
                    RoundedRectangle(cornerRadius: DSRadius.controlLg)
                        .stroke(
                            errorMessage == nil
                                ? Color.onboardingBorder
                                : Color.onboardingError,
                            lineWidth: errorMessage == nil ? 1 : 2
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: DSRadius.controlLg))
                .accessibilityLabel(label)
                .accessibilityIdentifier(identifier ?? "profile-input")

            if let errorMessage {
                OnboardingInlineError(message: errorMessage)
            }
        }
    }

    @ViewBuilder
    private var inputField: some View {
        if let focus {
            TextField(placeholder, text: $text)
                .focused(focus)
                .onSubmit { onSubmit?() }
        } else {
            TextField(placeholder, text: $text)
                .onSubmit { onSubmit?() }
        }
    }
}
