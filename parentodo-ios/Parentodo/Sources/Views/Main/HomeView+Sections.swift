import SwiftUI

extension HomeView {
    var visibleRowCount: Int {
        store.rescheduleItems.count
            + store.visibleHomeCategories.reduce(0) { total, category in
                total + store.todosFor(category).count
            }
    }

    var populatedHomeCategories: [TimeCategory] {
        Self.populatedCategories(in: store)
    }

    static func populatedCategories(in store: FamilyDataStore) -> [TimeCategory] {
        store.visibleHomeCategories.filter { !store.todosFor($0).isEmpty }
    }

    var todoScrollView: some View {
        GeometryReader { viewport in
            ScrollViewReader { proxy in
                scrollContent(proxy)
                    .background(
                        DSColor.surfacePage
                            .onTapGesture {
                                if expandedTodoId != nil {
                                    collapseExpandedTodo()
                                }
                            }
                    )
                    .coordinateSpace(.named(HomeViewLayout.scrollSpace))
                    .onPreferenceChange(HomeExpandedPanelBottomKey.self) { scrollMetrics.expandedPanelBottom = $0 }
                    .onChange(of: viewport.size.height, initial: true) { _, height in
                        scrollMetrics.viewportHeight = height
                    }
                    .task(id: notificationDeliveryKey) { await deliverNotification(using: proxy) }
            }
        }
    }

    private func scrollContent(_ proxy: ScrollViewProxy) -> some View {
        ScrollView {
            LazyVStack(spacing: .zero) {
                AdBannerView()
                    .padding(.horizontal, DSSpacing.space12)
                    .padding(.bottom, DSSpacing.space12)
                if !store.isLoaded, store.lastError == nil {
                    ProgressView(AppStrings.home("home.loading", defaultValue: "Loading todos…"))
                        .padding(.vertical, DSSpacing.space12)
                        .accessibilityIdentifier("home-loading")
                } else if !store.isLoaded, let loadError = store.lastError {
                    homeLoadError(loadError)
                } else if !store.hasVisibleHomeTodos {
                    emptyHomeState
                }
                if notificationViewModel.dedicatedTodo(in: store) != nil {
                    HomeSectionCard { notificationTargetRow(proxy) }
                }
                rescheduleSection(proxy)
                ForEach(populatedHomeCategories) { category in
                    HomeSectionCard {
                        timeSection(category, items: store.todosFor(category), proxy: proxy)
                    }
                }
            }
            .padding(.bottom, HomeViewLayout.bottomBarClearance)
            .animation(lifecycleDismissal, value: visibleRowCount)
        }
    }

    @ViewBuilder
    private func rescheduleSection(_ proxy: ScrollViewProxy) -> some View {
        if !store.rescheduleItems.isEmpty {
            HomeSectionCard {
                RescheduleHeaderView(count: store.rescheduleItems.count, isExpanded: $isRescheduleExpanded)
                if isRescheduleExpanded {
                    ForEach(identifiedRows(store.rescheduleItems, sectionPrefix: "reschedule")) { row in
                        HomeTodoRow(
                            todo: row.todo, displayTitle: store.displayTitle(for: row.todo),
                            memberName: store.subjectDisplayName(for: row.todo), rowID: row.id,
                            isExpanded: expandedTodoId == row.todo.id, lifecycleViewModel: lifecycleViewModel,
                            store: store, onExpand: { expandTodo(row.todo.id, scrollTarget: row.id, proxy: proxy) },
                            onScheduleEdit: { scheduleEditTodo = row.todo }, onComplete: completeTodo,
                            onCollapse: collapseExpandedTodo,
                            isSelectionMode: isSelectionMode,
                            isSelected: selectedTodoIds.contains(row.todo.id),
                            reservesBottomBand: expandedRowNeedsBand,
                            onToggleSelect: { toggleSelection(row.todo.id) },
                            onEdit: { todoEditTodo = row.todo }
                        )
                        .transition(.opacity)
                        .task(id: notificationDeliveryKey) { acknowledgeVisibleNotification(row.todo) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func timeSection(_ category: TimeCategory, items: [Todo], proxy: ScrollViewProxy) -> some View {
        TimeSectionHeader(category: category, onAdd: { showNewTodo = true }, isAddDisabled: isSelectionMode)
        if !items.isEmpty {
            ForEach(identifiedRows(items, sectionPrefix: category.id)) { row in
                HomeTodoRow(
                    todo: row.todo, displayTitle: store.displayTitle(for: row.todo),
                    memberName: store.subjectDisplayName(for: row.todo), rowID: row.id,
                    isExpanded: expandedTodoId == row.todo.id, lifecycleViewModel: lifecycleViewModel,
                    store: store, onExpand: { expandTodo(row.todo.id, scrollTarget: row.id, proxy: proxy) },
                    onScheduleEdit: { scheduleEditTodo = row.todo }, onComplete: completeTodo,
                    onCollapse: collapseExpandedTodo,
                    isSelectionMode: isSelectionMode,
                    isSelected: selectedTodoIds.contains(row.todo.id),
                    reservesBottomBand: expandedRowNeedsBand,
                    onToggleSelect: { toggleSelection(row.todo.id) },
                    onEdit: { todoEditTodo = row.todo }
                )
                .transition(.opacity)
                .task(id: notificationDeliveryKey) { acknowledgeVisibleNotification(row.todo) }
            }
        }
    }

    private func identifiedRows(_ todos: [Todo], sectionPrefix: String) -> [IdentifiedTodoRow] {
        todos.map { IdentifiedTodoRow(sectionPrefix: sectionPrefix, todo: $0) }
    }
}
