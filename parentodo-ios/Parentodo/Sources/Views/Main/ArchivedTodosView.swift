import SwiftUI

/// Archived Todos, from Home for all of them or from a Status row for that row's period.
struct ArchivedTodosView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(FamilyDataStore.self) private var store
    @State private var lifecycleViewModel = TodoLifecycleViewModel()
    var period: StatusPeriod = .all

    private var archivedTodos: [Todo] { store.archivedTodos(in: period) }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(AppStrings.common("archived.title", defaultValue: "Archived"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(DSColor.surfacePage, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Text(AppStrings.common("archived.title", defaultValue: "Archived"))
                            .dsText(.titleSection, ink: .body)
                            .accessibilityHidden(true)
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            dismiss()
                        } label: {
                            Text(AppStrings.common("app.action.done", defaultValue: "Done"))
                                .dsText(.body, ink: .accent)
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
        .tint(DSColor.inkAccent)
        .presentationCornerRadius(DSBottomSheet<EmptyView>.topRadius)
        .presentationBackground(DSColor.surfacePage)
        .presentationDragIndicator(.hidden)
    }

    @ViewBuilder
    private var content: some View {
        if archivedTodos.isEmpty {
            DSEmptyState(
                title: AppStrings.common("archived.empty.title", defaultValue: "No archived todos"),
                message: AppStrings.common(
                    "archived.empty.description",
                    defaultValue: "Todos you archive appear here and can be restored.")
            )
            .frame(maxHeight: .infinity, alignment: .top)
            .background(DSColor.surfacePage)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(archivedTodos) { todo in
                        archivedRow(todo)
                    }
                }
            }
            .background(DSColor.surfacePage)
        }
    }

    private func archivedRow(_ todo: Todo) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: DSSpacing.space12) {
                VStack(alignment: .leading, spacing: HomeViewLayout.compactTextSpacing) {
                    Text(store.displayTitle(for: todo))
                        .dsText(.body, ink: .body)
                    Text(WindowDisplayFormatter.format(
                        windowStart: todo.windowStart,
                        windowEnd: todo.windowEnd,
                        precision: todo.precision
                    ))
                    .dsText(.bodySmall, ink: .secondary)
                }
                Spacer()
                DSButton(
                    AppStrings.common("app.action.restore", defaultValue: "Restore"),
                    size: .medium,
                    accessibilityIdentifier: "archived-restore-\(todo.id)"
                ) {
                    lifecycleViewModel.restore(todo, store: store)
                }
                .disabled(!lifecycleViewModel.canRestore(todo, store: store))
                .accessibilityLabel(
                    String(
                        format: AppStrings.common("archived.restore.accessibility", defaultValue: "Restore %@"),
                        store.displayTitle(for: todo)
                    )
                )
            }
            .padding(.horizontal, DSSpacing.space24)
            .frame(minHeight: DSControlHeight.row)
            Rectangle().fill(.clear)
                .frame(height: DSLineWidth.divider)
                .dsSurface(.divider)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("archived-row-\(todo.id)")
    }
}
