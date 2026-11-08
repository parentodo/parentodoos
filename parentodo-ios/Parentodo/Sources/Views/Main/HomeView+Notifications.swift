import SwiftUI

extension HomeView {
    var notificationBlocked: Bool {
        !isActive || notificationInbox.hasActivePresentation || showNewTodo || showFilter
            || scheduleEditTodo != nil || pendingCompletionTodo != nil || showArchivedTodos
            || notificationViewModel.sheetIsPresented || lifecycleViewModel.isSoftDeleteConfirmationPresented
            || lifecycleViewModel.isPermanentDeleteConfirmationPresented
            || lifecycleViewModel.isArchiveConfirmationPresented
            || lifecycleViewModel.errorMessage != nil || store.guideUpgradeNotice != nil
    }

    var notificationDeliveryKey: HomeNotificationDeliveryKey {
        HomeNotificationDeliveryKey(
            intentID: notificationInbox.readyIntent?.id, todosRevision: store.todosRevision,
            blocked: notificationBlocked,
            expandedTodoID: "\(expandedTodoId ?? ""):\(notificationViewModel.scrolledIntentID?.uuidString ?? "")"
        )
    }

    func retryNotificationDelivery() { notificationViewModel.sheetIsPresented = false }

    func deliverNotification(using proxy: ScrollViewProxy) async {
        guard let intent = notificationInbox.readyIntent,
              notificationViewModel.canDeliver(
                intent, store: store, userID: appState.currentUserUID, blocked: notificationBlocked
              ) else { return }
        if intent.destination == .home {
            notificationInbox.acknowledge(intent.id)
            return
        }
        guard let todo = notificationViewModel.target(
                for: intent, store: store, userID: appState.currentUserUID, blocked: notificationBlocked
              ), case .todo(_, let action) = intent.destination else { return }
        store.clearHomeFilters()
        notificationViewModel.targetTodoID = todo.id
        expandedTodoId = todo.id
        expandedRowNeedsBand = false
        isRescheduleExpanded = true
        if action == .done { beginNotificationCompletion(todo, intentID: intent.id) }
        await Task.yield()
        guard !Task.isCancelled, notificationInbox.readyIntent?.id == intent.id else { return }
        proxy.scrollTo(notificationViewModel.rowID(for: todo), anchor: .center)
        notificationViewModel.scrolledIntentID = intent.id
    }

    private func beginNotificationCompletion(_ todo: Todo, intentID: UUID) {
        guard todo.status == .pending else {
            notificationInbox.acknowledge(intentID)
            return
        }
        guard store.mutationReadiness(for: todo.id).isReady else { return }
        notificationViewModel.completionIntentID = intentID
        completeTodo(todo)
    }

    func acknowledgeVisibleNotification(_ todo: Todo) {
        guard expandedTodoId == todo.id,
              let intent = notificationInbox.readyIntent,
              notificationViewModel.scrolledIntentID == intent.id,
              case .todo(let id, .open) = intent.destination, id == todo.id,
              notificationViewModel.target(
                for: intent, store: store, userID: appState.currentUserUID, blocked: notificationBlocked
              ) != nil else { return }
        notificationInbox.acknowledge(intent.id)
    }

    func scheduleEditSheet<Content: View>(_ content: Content) -> some View {
        content.sheet(item: $scheduleEditTodo, onDismiss: retryNotificationDelivery) { todo in
            ScheduleEditSheet(viewModel: ScheduleEditViewModel(todo: todo, store: store))
                .onAppear { notificationViewModel.sheetIsPresented = true }
                .analyticsScreen(.sheetScheduleEdit)
        }
    }

    func completionDateSheet<Content: View>(_ content: Content) -> some View {
        content.sheet(item: $pendingCompletionTodo, onDismiss: retryNotificationDelivery) { todo in
            TodoCompletionDateSheet(
                todoTitle: store.displayTitle(for: todo),
                onCancel: { pendingCompletionTodo = nil },
                onSave: { occurredOn in
                    pendingCompletionTodo = nil
                    if store.todos.first(where: { $0.id == todo.id })?.status == .pending {
                        store.toggleTodo(todo.id, occurredOn: occurredOn)
                        showCompletionUndo(for: todo)
                    }
                }
            )
            .analyticsScreen(.sheetCompletionDate)
            .onAppear {
                notificationViewModel.sheetIsPresented = true
                if let id = notificationViewModel.completionIntentID, notificationInbox.readyIntent?.id == id {
                    notificationInbox.acknowledge(id)
                    notificationViewModel.completionIntentID = nil
                }
            }
        }
    }

    @ViewBuilder
    func notificationTargetRow(_ proxy: ScrollViewProxy) -> some View {
        if let todo = notificationViewModel.dedicatedTodo(in: store) {
            HomeTodoRow(
                todo: todo, displayTitle: store.displayTitle(for: todo),
                memberName: store.subjectDisplayName(for: todo),
                rowID: notificationViewModel.rowID(for: todo), isExpanded: expandedTodoId == todo.id,
                lifecycleViewModel: lifecycleViewModel, store: store,
                onExpand: { expandTodo(todo.id, scrollTarget: notificationViewModel.rowID(for: todo), proxy: proxy) },
                onScheduleEdit: { scheduleEditTodo = todo }, onComplete: completeTodo,
                onCollapse: collapseExpandedTodo, reservesBottomBand: expandedRowNeedsBand
            )
            .task(id: notificationDeliveryKey) { acknowledgeVisibleNotification(todo) }
        }
    }
}
