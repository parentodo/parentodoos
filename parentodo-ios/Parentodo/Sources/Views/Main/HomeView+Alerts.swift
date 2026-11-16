import SwiftUI

let lifecycleDismissal = Animation.easeInOut(duration: 0.25)

extension HomeView {
    var emptyHomeState: some View {
        ContentUnavailableView {
            Label {
                Text(AppStrings.home("home.empty.title", defaultValue: "No todos yet"))
            } icon: {
                Image(systemName: "checklist")
                    .accessibilityHidden(true)
            }
        } description: {
            Text(emptyHomeDescription)
        } actions: {
            Button(AppStrings.home("home.accessibility.add_todo", defaultValue: "Add todo")) {
                showNewTodo = true
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("home-empty-add-todo-button")
        }
        .padding(.vertical, DSSpacing.space12)
        .accessibilityIdentifier("home-empty-state")
    }

    func homeLoadError(_ message: String) -> some View {
        VStack(spacing: DSSpacing.space8) {
            Text(AppStrings.home("home.error.title", defaultValue: "Could not load your todos"))
                .font(.zenMaru(DSFont.body, relativeTo: .body))
            Text(message)
                .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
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
        .padding(.horizontal, DSSpacing.space16)
        .padding(.vertical, DSSpacing.space12)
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
        mutationErrorAlert(content).rootDialog(
            lifecycleDialog, owner: "home.lifecycle", isActive: isActive
        ) { dialog in
            dialog.modal(dismiss: { dismiss(dialog) }, confirm: { confirm(dialog) })
        }
    }

    // Stays a system alert: a store mutation can fail while a sheet is up, and an overlay
    // would sit behind that sheet.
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

    func guideUpdateAlert<Content: View>(_ content: Content) -> some View {
        content.rootDialog(
            store.guideUpgradeNotice.map(HomeDialog.guideUpdate), owner: "home.guide-update", isActive: isActive
        ) { dialog in
            dialog.modal(dismiss: { dismiss(dialog) }, confirm: {})
        }
    }

    private var lifecycleDialog: HomeDialog? {
        if let message = lifecycleViewModel.errorMessage { return .lifecycleError(message) }
        if lifecycleViewModel.isPermanentDeleteConfirmationPresented { return .permanentDelete }
        if lifecycleViewModel.isArchiveConfirmationPresented { return .archive }
        return nil
    }

    private func dismiss(_ dialog: HomeDialog) {
        switch dialog {
        case .lifecycleError: lifecycleViewModel.errorMessage = nil
        case .permanentDelete: lifecycleViewModel.cancelPermanentDeleteConfirmation()
        case .archive: lifecycleViewModel.cancelArchiveConfirmation()
        case .guideUpdate: store.guideUpgradeNotice = nil
        }
    }

    private func confirm(_ dialog: HomeDialog) {
        withAnimation(lifecycleDismissal) {
            switch dialog {
            case .permanentDelete:
                expandedTodoId = nil
                lifecycleViewModel.confirmPermanentDelete(store: store)
            case .archive:
                expandedTodoId = nil
                lifecycleViewModel.confirmArchive(store: store)
            case .lifecycleError, .guideUpdate:
                break
            }
        }
    }
}

/// The Home dialogs, in the order a system alert showed their title, message and buttons.
/// `dismiss` is the cancel or acknowledge button; `confirm` is the archive or delete button.
enum HomeDialog: Equatable {
    case lifecycleError(String)
    case permanentDelete
    case archive
    case guideUpdate(String)

    @MainActor
    func modal(
        dismiss: @escaping @MainActor () -> Void,
        confirm: @escaping @MainActor () -> Void
    ) -> DSModal<EmptyView> {
        DSModal(title: title, message: message, actions: actions(dismiss: dismiss, confirm: confirm))
    }

    private var title: String {
        switch self {
        case .lifecycleError: AppStrings.home("home.alert.error.title", defaultValue: "Lifecycle Error")
        case .permanentDelete: AppStrings.home("home.alert.permanent_delete.title", defaultValue: "Permanent Delete")
        case .archive: AppStrings.home("home.alert.archive.title", defaultValue: "Archive Todo")
        case .guideUpdate: AppStrings.home("home.alert.guide_update.title", defaultValue: "Guide Update")
        }
    }

    private var message: String? {
        switch self {
        case let .lifecycleError(message), let .guideUpdate(message):
            message.isEmpty ? nil : message
        case .permanentDelete:
            AppStrings.home(
                "home.alert.permanent_delete.message",
                defaultValue: "Permanently deletes the selected deleted todo."
            )
        case .archive:
            AppStrings.home(
                "home.alert.archive.message",
                defaultValue: "Archived todos leave this list. You can restore them from the archive."
            )
        }
    }

    @MainActor
    private func actions(
        dismiss: @escaping @MainActor () -> Void,
        confirm: @escaping @MainActor () -> Void
    ) -> [DSRoleAction] {
        let cancelTitle = AppStrings.common("app.action.cancel", defaultValue: "Cancel")
        let confirmTitle = AppStrings.common("app.action.confirm", defaultValue: "Confirm")
        switch self {
        case .lifecycleError:
            return [Self.action(.primary, confirmTitle, id: "home-dialog-lifecycle-error-confirm", dismiss)]
        case .guideUpdate:
            return [Self.action(.primary, confirmTitle, id: "home-dialog-guide-update-confirm", dismiss)]
        case .permanentDelete:
            return [
                Self.action(.cancel, cancelTitle, id: "home-dialog-permanent-delete-cancel", dismiss),
                Self.action(
                    .destructive,
                    AppStrings.home("home.lifecycle.permanent_delete", defaultValue: "Permanent Delete"),
                    id: "home-dialog-permanent-delete-confirm",
                    confirm
                )
            ]
        case .archive:
            return [
                Self.action(.cancel, cancelTitle, id: "home-dialog-archive-cancel", dismiss),
                Self.action(
                    .primary,
                    AppStrings.home("home.lifecycle.archive", defaultValue: "Archive"),
                    id: "home-dialog-archive-confirm",
                    confirm
                )
            ]
        }
    }

    private static func action(
        _ role: DSActionRole, _ title: String, id: String, _ perform: @escaping @MainActor () -> Void
    ) -> DSRoleAction {
        DSRoleAction(role, DSAction(title, accessibilityIdentifier: id, perform: perform))
    }
}
