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
                .font(.caption.weight(.semibold))
                .foregroundColor(.white)
            Text(todoTitle)
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.85))
                .lineLimit(2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(todoTitle) completed")
    }

    private var undoButton: some View {
        Button("Undo", action: onUndo)
            .font(.callout.weight(.bold))
            .foregroundColor(.parentodoPinkDark)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .background(Color.white)
            .clipShape(Capsule())
            .accessibilityLabel("Undo completion")
            .accessibilityHint("Restores \(todoTitle) to pending")
            .accessibilityIdentifier("todo-completion-undo-button")
    }

    private var dismissButton: some View {
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .font(.caption.weight(.bold))
                .foregroundColor(.white.opacity(0.9))
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Dismiss undo")
        .accessibilityHint("Closes the completion undo message")
        .accessibilityIdentifier("todo-completion-undo-dismiss")
    }
}
