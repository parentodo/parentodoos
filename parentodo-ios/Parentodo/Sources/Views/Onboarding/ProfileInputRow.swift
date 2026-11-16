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
        VStack(alignment: .leading, spacing: DSSpacing.space8) {
            DSFieldChrome(lines: .single, state: fieldState) {
                inputField
            }

            if let errorMessage {
                OnboardingInlineError(message: errorMessage)
            }
        }
    }

    private var fieldState: DSFieldState {
        let validation = errorMessage.map { DSTextField.Validation.invalid(message: $0) } ?? .valid
        return DSFieldState(isEnabled: true, isFocused: focus?.wrappedValue ?? false, validation: validation)
    }

    @ViewBuilder
    private var inputField: some View {
        if let focus {
            textField.focused(focus)
        } else {
            textField
        }
    }

    private var textField: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(DSInk.secondary.color))
            .dsText(.body, ink: .input)
            .tint(DSColor.fillPrimary)
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .submitLabel(.next)
            .onSubmit { onSubmit?() }
            .accessibilityLabel(
                label + ", " + AppStrings.onboarding("onboarding.field.required", defaultValue: "required")
            )
            .accessibilityHint(errorMessage ?? "")
            .accessibilityIdentifier(identifier ?? "profile-input")
    }
}
