import SwiftUI

// MARK: - Section Label (shared by New Todo and Edit Todo)

struct NewEditSectionLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .dsText(.titleSection)
            .padding(.horizontal, DSSpacing.space24)
    }
}

// MARK: - Labeled Pill Text Field

/// `DSTextField` owns its focus, but the title field is focused from outside when Save finds it
/// empty, so this draws the same row from the caller's focus binding.
struct FormPillTextField: View {
    let label: String
    @Binding var text: String
    let placeholder: String
    var errorMessage: String?
    var identifier: String = ""
    let focus: FocusState<Bool>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space8) {
            NewEditSectionLabel(title: label)
            DSFieldChrome(lines: .single, state: state) {
                TextField(
                    "", text: $text,
                    prompt: Text(placeholder).foregroundStyle(DSInk.secondary.color)
                )
                .dsText(.body, ink: .input)
                .tint(DSColor.fillPrimary)
                .focused(focus)
                .accessibilityLabel(label)
                .accessibilityHint(errorMessage ?? "")
                .accessibilityIdentifier(identifier)
            }
            .contentShape(Rectangle())
            .onTapGesture { focus.wrappedValue = true }
            .padding(.horizontal, DSSpacing.space24)
        }
    }

    private var state: DSFieldState {
        DSFieldState(
            isEnabled: true,
            isFocused: focus.wrappedValue,
            validation: errorMessage.map { .invalid(message: $0) } ?? .valid
        )
    }
}
