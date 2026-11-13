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
            inputField
                .font(.zenMaru(16, relativeTo: .body))
                .foregroundStyle(Color.onboardingHeadingText)
                .multilineTextAlignment(.center)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .padding(.horizontal, DSSpacing.componentPaddingXSm)
                .frame(maxWidth: .infinity, minHeight: DSControlHeight.field)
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
                .accessibilityLabel(
                    label + ", " + AppStrings.onboarding("onboarding.field.required", defaultValue: "required")
                )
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
                .accessibilityIdentifier("onboarding-field-\(placeholder)")
        } else {
            TextField(placeholder, text: $text)
                .onSubmit { onSubmit?() }
                .accessibilityIdentifier("onboarding-field-\(placeholder)")
        }
    }
}
