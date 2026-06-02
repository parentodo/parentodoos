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
        HStack(spacing: 12) {
            label
            Spacer()
            undoButton
            dismissButton
        }
        .padding(14)
        .background(Color.black.opacity(0.86))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(radius: 12, y: 4)
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("완료됨")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
            Text(todoTitle)
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.85))
                .lineLimit(1)
        }
    }

    private var undoButton: some View {
        Button("Undo", action: onUndo)
            .font(.system(size: 14, weight: .bold))
            .foregroundColor(.parentodoPinkDark)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.white)
            .clipShape(Capsule())
            .accessibilityIdentifier("todo-completion-undo-button")
    }

    private var dismissButton: some View {
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(.white.opacity(0.9))
        }
        .accessibilityLabel("Dismiss undo")
        .accessibilityIdentifier("todo-completion-undo-dismiss")
    }
}
