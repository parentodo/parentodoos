import SwiftUI

let lifecycleDismissal = Animation.easeInOut(duration: 0.25)

extension HomeView {
    var emptyHomeState: some View {
        DSEmptyState(
            title: AppStrings.home("home.empty.title", defaultValue: "No todos yet"),
            message: emptyHomeDescription,
            action: DSAction(
                AppStrings.home("home.accessibility.add_todo", defaultValue: "Add todo"),
                accessibilityIdentifier: "home-empty-add-todo-button"
            ) { showNewTodo = true }
        )
        .padding(.horizontal, DSSpacing.space24)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home-empty-state")
    }

    func homeLoadError(_ message: String) -> some View {
        DSEmptyState(
            title: AppStrings.home("home.error.title", defaultValue: "Could not load your todos"),
            message: message,
            action: DSAction(
                AppStrings.common("app.action.retry", defaultValue: "Retry"),
                accessibilityIdentifier: "home-load-retry-button"
            ) {
                Task { @MainActor in
                    if let uid = appState.currentUserUID {
                        await store.retryLoad(uid: uid)
                    }
                }
            }
        )
        .padding(.horizontal, DSSpacing.space24)
        .accessibilityElement(children: .contain)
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
                get: { store.mutationError != nil || store.locallyEndedAlertMessage != nil },
                set: { if !$0 { dismissMutationAlert() } }
            )
        ) {
            Button(AppStrings.common("app.action.ok", defaultValue: "OK"), role: .cancel) {
                dismissMutationAlert()
            }
        } message: {
            Text(store.mutationError ?? store.locallyEndedAlertMessage ?? "")
        }
    }

    /// A live error first; then an op this device ended itself (LC5e), shown once.
    private func dismissMutationAlert() {
        if store.mutationError != nil { store.dismissMutationError() } else { store.dismissLocallyEndedAlert() }
    }

    func guideUpdateAlert<Content: View>(_ content: Content) -> some View {
        content.rootDialog(
            guideNoticeDialog, owner: "home.guide-update", isActive: isActive
        ) { dialog in
            dialog.modal(dismiss: { dismiss(dialog) }, confirm: {})
        }
    }

    private var guideNoticeDialog: HomeDialog? {
        if let notice = store.guideUpgradeNotice { return .guideUpdate(notice) }
        return store.guideEndedNotice.map { .guideAddNotice($0) }
    }

    private var lifecycleDialog: HomeDialog? {
        if let message = lifecycleViewModel.errorMessage { return .lifecycleError(message) }
        if lifecycleViewModel.isPermanentDeleteConfirmationPresented { return .permanentDelete }
        if lifecycleViewModel.isArchiveConfirmationPresented { return .archive }
        if let revertIntervalPrompt { return .revertIntervalViolation(revertIntervalPrompt) }
        return nil
    }

    private func dismiss(_ dialog: HomeDialog) {
        switch dialog {
        case .lifecycleError: lifecycleViewModel.errorMessage = nil
        case .permanentDelete: lifecycleViewModel.cancelPermanentDeleteConfirmation()
        case .archive: lifecycleViewModel.cancelArchiveConfirmation()
        case .guideUpdate: store.dismissGuideUpgradeNotice()
        case .guideAddNotice: store.dismissGuideEndedNotice()
        case .revertIntervalViolation: revertIntervalPrompt = nil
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
            case let .revertIntervalViolation(prompt):
                if store.todos.first(where: { $0.id == prompt.todoId })?.status == .done {
                    store.toggleTodo(prompt.todoId)
                }
                revertIntervalPrompt = nil
            case .lifecycleError, .guideUpdate, .guideAddNotice:
                break
            }
        }
    }
}

/// The Home dialogs, in the order a system alert showed their title, message and buttons.
/// `dismiss` is the cancel or acknowledge button; `confirm` is the archive, delete or undo button.
enum HomeDialog: Equatable {
    case lifecycleError(String)
    case permanentDelete
    case archive
    case guideUpdate(String)
    /// A Guide add created no Todo: every item had already ended (S-6), or the add was refused.
    case guideAddNotice(GuideEndedNotice)
    /// SR-097: undoing a completion would leave the Todo inside its minimum interval.
    case revertIntervalViolation(RevertIntervalPrompt)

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
        case let .guideAddNotice(notice): notice.title
        case .revertIntervalViolation:
            AppStrings.home("home.alert.revert_interval.title", defaultValue: "Undo Completion")
        }
    }

    private var message: String? {
        switch self {
        case let .lifecycleError(message), let .guideUpdate(message):
            message.isEmpty ? nil : message
        case let .guideAddNotice(notice):
            notice.message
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
        case let .revertIntervalViolation(prompt):
            prompt.message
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
        case .guideAddNotice:
            return [Self.action(.primary, confirmTitle, id: "home-dialog-guide-items-ended-confirm", dismiss)]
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
        case .revertIntervalViolation:
            return [
                Self.action(.cancel, cancelTitle, id: "home-dialog-revert-interval-cancel", dismiss),
                Self.action(
                    .primary,
                    AppStrings.home("home.alert.revert_interval.confirm", defaultValue: "Undo"),
                    id: "home-dialog-revert-interval-confirm",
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

/// SR-097: the revert confirmation names the previous Todo, the reverted Todo and the interval,
/// as docs/data-model-decisions.md ("Done → Pending revert") asks, and the badge the Todo gets.
struct RevertIntervalPrompt: Equatable {
    let todoId: String
    let todoTitle: String
    let previousTitle: String
    let interval: String

    var message: String {
        String(
            format: AppStrings.home(
                "home.alert.revert_interval.message",
                defaultValue: "“%2$@” must be at least %3$@ after “%1$@”, so undoing breaks the interval. "
                    + "Continue? “%2$@” will show the “Interval conflict” badge."
            ),
            previousTitle, todoTitle, interval
        )
    }
}
