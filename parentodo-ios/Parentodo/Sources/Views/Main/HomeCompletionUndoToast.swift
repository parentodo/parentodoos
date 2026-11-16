import SwiftUI

struct CompletionUndoPrompt: Identifiable, Equatable {
    let id = UUID()
    let todoId: String
    let todoTitle: String
}

struct CompletionUndoToast: View {
    let todoTitle: String
    let onUndo: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: DSSpacing.space8) {
            label
            undoButton
            dismissButton
        }
        .padding(.vertical, DSSpacing.space12)
        .padding(.horizontal, DSSpacing.space16)
        .dsSurface(.sectionCard)
        .onAppear {
            AccessibilityNotification.Announcement(
                String(
                    format: AppStrings.home("home.toast.announcement", defaultValue: "%@ completed"),
                    todoTitle
                )
            ).post()
        }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space2) {
            Text(AppStrings.home("home.toast.completed", defaultValue: "Completed"))
                .dsText(.bodySmall, ink: .heading)
            Text(todoTitle)
                .dsText(.bodySmall)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(todoTitle) \(AppStrings.home("home.toast.completed", defaultValue: "completed"))"
        )
    }

    private var undoButton: some View {
        DSButton(
            AppStrings.home("home.toast.undo", defaultValue: "Undo"),
            variant: .pinkLight, size: .small,
            accessibilityIdentifier: "todo-completion-undo-button",
            action: onUndo
        )
        .accessibilityLabel(AppStrings.home("home.toast.undo.accessibility", defaultValue: "Undo completion"))
        .accessibilityHint(
            String(
                format: AppStrings.home("home.toast.undo.hint", defaultValue: "Restores %@ to pending"),
                todoTitle
            )
        )
    }

    private var dismissButton: some View {
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: DSGlyphSize.small, height: DSGlyphSize.small)
                .foregroundStyle(DSInk.secondary.color)
                .frame(width: DSControlHeight.iconCell, height: DSControlHeight.iconCell)
                .dsMinimumHitArea()
                .accessibilityHidden(true)
        }
        .buttonStyle(DSFlatButtonStyle())
        .accessibilityLabel(AppStrings.home("home.toast.dismiss.accessibility", defaultValue: "Dismiss undo"))
        .accessibilityHint(
            AppStrings.home("home.toast.dismiss.hint", defaultValue: "Closes the completion undo message")
        )
        .accessibilityIdentifier("todo-completion-undo-dismiss")
    }
}
