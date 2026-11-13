import SwiftUI

// MARK: - Section Label (shared by New Todo and Edit Todo)

struct NewEditSectionLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .parentodoFont(14, weight: .semibold)
            .foregroundColor(.secondary)
            .padding(.horizontal, DSSpacing.screenMarginFrame)
    }
}

// MARK: - Labeled Pill Text Field

struct FormPillTextField: View {
    let label: String
    @Binding var text: String
    let placeholder: String
    var showsError: Bool = false
    var identifier: String = ""
    let focus: FocusState<Bool>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NewEditSectionLabel(title: label)
            TextField(placeholder, text: $text)
                .font(.zenMaru(16, relativeTo: .body))
                .foregroundColor(Color.onboardingHeadingText)
                .focused(focus)
                .padding(.horizontal, DSSpacing.componentPaddingXSm)
                .frame(height: DSControlHeight.field)
                .background(
                    RoundedRectangle(cornerRadius: DSRadius.controlLg)
                        .stroke(
                            showsError ? Color.onboardingError : Color.onboardingBorder,
                            lineWidth: showsError ? 2 : 1
                        )
                )
                .padding(.horizontal, DSSpacing.screenMarginFrame)
                .accessibilityIdentifier(identifier)
        }
    }
}

// MARK: - Labeled Pill Text Editor

struct FormPillTextEditor: View {
    let label: String
    @Binding var text: String
    var identifier: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NewEditSectionLabel(title: label)
            TextEditor(text: $text)
                .font(.zenMaru(16, relativeTo: .body))
                .foregroundColor(Color.onboardingHeadingText)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 120)
                .padding(.horizontal, DSSpacing.componentPaddingXSm)
                .background(
                    RoundedRectangle(cornerRadius: DSRadius.controlLg)
                        .stroke(Color.onboardingBorder, lineWidth: 1)
                )
                .padding(.horizontal, DSSpacing.screenMarginFrame)
                .accessibilityIdentifier(identifier)
        }
    }
}
