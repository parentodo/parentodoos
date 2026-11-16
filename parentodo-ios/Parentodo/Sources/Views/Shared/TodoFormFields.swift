import SwiftUI

// MARK: - Section Label (shared by New Todo and Edit Todo)

struct NewEditSectionLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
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
                .font(.zenMaru(DSFont.body, relativeTo: .body))
                .foregroundColor(DSColor.inkHeading)
                .focused(focus)
                .padding(.horizontal, DSSpacing.componentPaddingXSm)
                .frame(height: DSControlHeight.field)
                .background(
                    RoundedRectangle(cornerRadius: DSRadius.controlLg)
                        .stroke(
                            showsError ? DSColor.inkAccent : DSColor.strokeControl,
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
                .font(.zenMaru(DSFont.body, relativeTo: .body))
                .foregroundColor(DSColor.inkHeading)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 120)
                .padding(.horizontal, DSSpacing.componentPaddingXSm)
                .background(
                    RoundedRectangle(cornerRadius: DSRadius.controlLg)
                        .stroke(DSColor.strokeControl, lineWidth: 1)
                )
                .padding(.horizontal, DSSpacing.screenMarginFrame)
                .accessibilityIdentifier(identifier)
        }
    }
}
