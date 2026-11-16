import SwiftUI

struct ArchivedTodosView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(FamilyDataStore.self) private var store
    @State private var lifecycleViewModel = TodoLifecycleViewModel()

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(AppStrings.common("archived.title", defaultValue: "Archived"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(AppStrings.common("app.action.done", defaultValue: "Done")) {
                            dismiss()
                        }
                    }
                }
                .alert(
                    AppStrings.home("home.alert.error.title", defaultValue: "Lifecycle Error"),
                    isPresented: Binding(
                        get: { lifecycleViewModel.errorMessage != nil },
                        set: { if !$0 { lifecycleViewModel.errorMessage = nil } }
                    )
                ) {
                    Button(AppStrings.common("app.action.confirm", defaultValue: "Confirm"), role: .cancel) {
                        lifecycleViewModel.errorMessage = nil
                    }
                } message: {
                    Text(lifecycleViewModel.errorMessage ?? "")
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.archivedTodos.isEmpty {
            ContentUnavailableView {
                Label {
                    Text(AppStrings.common("archived.empty.title", defaultValue: "No archived todos"))
                } icon: {
                    Image(systemName: "archivebox")
                        .accessibilityHidden(true)
                }
            } description: {
                Text(AppStrings.common(
                    "archived.empty.description",
                    defaultValue: "Todos you archive appear here and can be restored.")
                )
            }
        } else {
            List(store.archivedTodos) { todo in
                archivedRow(todo)
            }
        }
    }

    private func archivedRow(_ todo: Todo) -> some View {
        HStack(spacing: DSSpacing.space12) {
            VStack(alignment: .leading, spacing: HomeViewLayout.compactTextSpacing) {
                Text(store.displayTitle(for: todo))
                    .font(.zenMaru(DSFont.body, relativeTo: .body))
                Text(WindowDisplayFormatter.format(
                    windowStart: todo.windowStart,
                    windowEnd: todo.windowEnd,
                    precision: todo.precision
                ))
                .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                .foregroundColor(.secondary)
            }
            Spacer()
            Button(AppStrings.common("app.action.restore", defaultValue: "Restore")) {
                lifecycleViewModel.restore(todo, store: store)
            }
            .buttonStyle(.bordered)
            .disabled(!lifecycleViewModel.canRestore(todo, store: store))
            .accessibilityLabel(
                String(
                    format: AppStrings.common("archived.restore.accessibility", defaultValue: "Restore %@"),
                    store.displayTitle(for: todo)
                )
            )
            .accessibilityIdentifier("archived-restore-\(todo.id)")
        }
        .accessibilityIdentifier("archived-row-\(todo.id)")
    }
}
