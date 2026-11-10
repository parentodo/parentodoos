import SwiftUI

let lifecycleDismissal = Animation.easeInOut(duration: 0.25)

extension HomeView {
    var emptyHomeState: some View {
        ContentUnavailableView {
            Label(
                AppStrings.home("home.empty.title", defaultValue: "No todos yet"),
                systemImage: "checklist"
            )
        } description: {
            Text(emptyHomeDescription)
        } actions: {
            Button(AppStrings.home("home.accessibility.add_todo", defaultValue: "Add todo")) {
                showNewTodo = true
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("home-empty-add-todo-button")
        }
        .padding(.vertical, DSSpacing.componentPaddingYMd)
        .accessibilityIdentifier("home-empty-state")
    }

    func homeLoadError(_ message: String) -> some View {
        VStack(spacing: DSSpacing.gapSm) {
            Text(AppStrings.home("home.error.title", defaultValue: "Could not load your todos"))
                .parentodoFont(15, weight: .semibold)
            Text(message)
                .parentodoFont(13)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button(AppStrings.common("app.action.retry", defaultValue: "Retry")) {
                Task { @MainActor in
                    if let uid = appState.currentUserUID {
                        await store.retryLoad(uid: uid)
                    }
                }
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("home-load-retry-button")
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, DSSpacing.screenMarginMd)
        .padding(.vertical, DSSpacing.componentPaddingYMd)
        .accessibilityIdentifier("home-load-error")
    }

    private var emptyHomeDescription: String {
        if store.visibleHomeCategories.isEmpty {
            return AppStrings.home(
                "home.empty.all_sections_hidden",
                defaultValue: "All period sections are hidden. Turn them back on in Settings."
            )
        }
        if store.hasHomeFilters {
            return AppStrings.home("home.empty.filtered", defaultValue: "No todos match your filters.")
        }
        if !store.archivedTodos.isEmpty {
            return AppStrings.home(
                "home.empty.archived_description",
                defaultValue: "Everything is archived. Open the archive to restore a todo."
            )
        }
        return AppStrings.home("home.empty.description", defaultValue: "Add your first todo and it will show up here.")
    }

    func lifecycleAlerts<Content: View>(_ content: Content) -> some View {
        mutationErrorAlert(
            permanentDeleteAlert(softDeleteAlert(archiveAlert(content)))
        ).alert(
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

    func mutationErrorAlert<Content: View>(_ content: Content) -> some View {
        content.alert(
            AppStrings.common("app.alert.error", defaultValue: "Error"),
            isPresented: Binding(
                get: { store.mutationError != nil },
                set: { if !$0 { store.mutationError = nil } }
            )
        ) {
            Button(AppStrings.common("app.action.ok", defaultValue: "OK"), role: .cancel) {
                store.mutationError = nil
            }
        } message: {
            Text(store.mutationError ?? "")
        }
    }

    func softDeleteAlert<Content: View>(_ content: Content) -> some View {
        content.alert(
            AppStrings.home("home.alert.delete.title", defaultValue: "Delete Todo"),
            isPresented: Binding(
                get: { lifecycleViewModel.isSoftDeleteConfirmationPresented },
                set: { if !$0 { lifecycleViewModel.cancelSoftDeleteConfirmation() } }
            )
        ) {
            Button(AppStrings.common("app.action.cancel", defaultValue: "Cancel"), role: .cancel) {
                lifecycleViewModel.cancelSoftDeleteConfirmation()
            }
            Button(AppStrings.home("home.lifecycle.delete", defaultValue: "Delete"), role: .destructive) {
                withAnimation(lifecycleDismissal) {
                    expandedTodoId = nil
                    lifecycleViewModel.confirmSoftDelete(store: store)
                }
            }
        } message: {
            Text(AppStrings.home(
                "home.alert.delete.message",
                defaultValue: "Moves the selected todo to deleted todos.")
            )
        }
    }

    func archiveAlert<Content: View>(_ content: Content) -> some View {
        content.alert(
            AppStrings.home("home.alert.archive.title", defaultValue: "Archive Todo"),
            isPresented: Binding(
                get: { lifecycleViewModel.isArchiveConfirmationPresented },
                set: { if !$0 { lifecycleViewModel.cancelArchiveConfirmation() } }
            )
        ) {
            Button(AppStrings.common("app.action.cancel", defaultValue: "Cancel"), role: .cancel) {
                lifecycleViewModel.cancelArchiveConfirmation()
            }
            Button(AppStrings.home("home.lifecycle.archive", defaultValue: "Archive")) {
                withAnimation(lifecycleDismissal) {
                    expandedTodoId = nil
                    lifecycleViewModel.confirmArchive(store: store)
                }
            }
        } message: {
            Text(AppStrings.home(
                "home.alert.archive.message",
                defaultValue: "Archived todos leave this list. You can restore them from the archive."
            ))
        }
    }

    func permanentDeleteAlert<Content: View>(_ content: Content) -> some View {
        content.alert(
            AppStrings.home("home.alert.permanent_delete.title", defaultValue: "Permanent Delete"),
            isPresented: Binding(
                get: { lifecycleViewModel.isPermanentDeleteConfirmationPresented },
                set: { if !$0 { lifecycleViewModel.cancelPermanentDeleteConfirmation() } }
            )
        ) {
            Button(AppStrings.common("app.action.cancel", defaultValue: "Cancel"), role: .cancel) {
                lifecycleViewModel.cancelPermanentDeleteConfirmation()
            }
            Button(
                AppStrings.home("home.lifecycle.permanent_delete", defaultValue: "Permanent Delete"),
                role: .destructive
            ) {
                withAnimation(lifecycleDismissal) {
                    expandedTodoId = nil
                    lifecycleViewModel.confirmPermanentDelete(store: store)
                }
            }
        } message: {
            Text(
                AppStrings.home(
                    "home.alert.permanent_delete.message",
                    defaultValue: "Permanently deletes the selected deleted todo."
                )
            )
        }
    }

    func guideUpdateAlert<Content: View>(_ content: Content) -> some View {
        content.alert(
            AppStrings.home("home.alert.guide_update.title", defaultValue: "Guide Update"),
            isPresented: Binding(
                get: { store.guideUpgradeNotice != nil },
                set: { if !$0 { store.guideUpgradeNotice = nil } }
            )
        ) {
            Button(AppStrings.common("app.action.confirm", defaultValue: "Confirm"), role: .cancel) {
                store.guideUpgradeNotice = nil
            }
        } message: {
            Text(store.guideUpgradeNotice ?? "")
        }
    }
}
