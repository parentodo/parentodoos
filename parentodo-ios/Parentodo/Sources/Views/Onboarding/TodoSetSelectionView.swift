import SwiftUI

struct TodoSetSelectionView: View {
    @Bindable var state: OnboardingState
    var onBack: () -> Void
    var onComplete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Header
                    VStack(alignment: .leading, spacing: 8) {
                        Text("必要なものを選んでね")
                            .font(.system(size: 24, weight: .bold))
                        Text("後から追加・削除できます")
                            .font(.system(size: 16))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 20)

                    // Todo set list
                    VStack(spacing: 12) {
                        ForEach(HardcodedData.todoSets) { todoSet in
                            Button {
                                if state.selectedTodoSets.contains(todoSet.title) {
                                    state.selectedTodoSets.remove(todoSet.title)
                                } else {
                                    state.selectedTodoSets.insert(todoSet.title)
                                }
                            } label: {
                                HStack(spacing: 16) {
                                    Image(systemName: todoSet.icon)
                                        .font(.system(size: 24))
                                        .foregroundColor(.parentodoPinkDark)
                                        .frame(width: 48, height: 48)
                                        .background(Color.parentodoPink.opacity(0.3))
                                        .cornerRadius(12)

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(todoSet.title)
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundColor(.primary)
                                        Text(todoSet.subtitle)
                                            .font(.system(size: 13))
                                            .foregroundColor(.secondary)
                                    }

                                    Spacer()

                                    Image(systemName: state.selectedTodoSets.contains(todoSet.title)
                                          ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 24))
                                        .foregroundColor(state.selectedTodoSets.contains(todoSet.title)
                                                         ? .parentodoPinkDark : .gray.opacity(0.4))
                                }
                                .padding(16)
                                .background(
                                    RoundedRectangle(cornerRadius: 16)
                                        .stroke(state.selectedTodoSets.contains(todoSet.title)
                                                ? Color.parentodoPinkDark : Color.gray.opacity(0.2), lineWidth: 2)
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                }
            }

            // Dual buttons
            DualBottomButtons(
                backTitle: "戻る",
                nextTitle: "完了",
                onBack: onBack,
                onNext: onComplete
            )
        }
        .navigationBarBackButtonHidden()
    }
}
