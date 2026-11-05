import SwiftUI

struct ActivityFeedView: View {
    @Environment(FamilyDataStore.self) private var store
    @State private var startDate = ActivityFeedDateRange.currentMonthStart()
    @State private var endDate = ActivityFeedDateRange.currentMonthEnd()
    @State private var actionFilter: TodoActivityAction = .todoDone
    @State private var loadTask: Task<Void, Never>?
    @State private var scheduleEditTodo: Todo?

    private var filteredActivities: [TodoActivity] {
        store.activityFeed.filter { $0.action == actionFilter }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filterPanel
                content
            }
            .navigationTitle(AppStrings.localized("activity.title", defaultValue: "Activity"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(AppStrings.localized("activity.action.reload", defaultValue: "Reload")) {
                        reload()
                    }
                        .accessibilityIdentifier("activity-reload")
                }
            }
            .task { await load() }
            .sheet(item: $scheduleEditTodo) { todo in
                ScheduleEditSheet(viewModel: ScheduleEditViewModel(todo: todo, store: store))
                    .blocksNotificationDelivery()
            }
        }
        .onDisappear {
            loadTask?.cancel()
        }
        .accessibilityIdentifier("activity-feed")
    }

    private var filterPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker(AppStrings.localized("activity.filter.action", defaultValue: "Action"), selection: $actionFilter) {
                Text(TodoActivityAction.todoDone.feedFilterTitle).tag(TodoActivityAction.todoDone)
                Text(TodoActivityAction.todoShifted.feedFilterTitle).tag(TodoActivityAction.todoShifted)
                Text(TodoActivityAction.guideUpgradeApplied.feedFilterTitle).tag(TodoActivityAction.guideUpgradeApplied)
                Text(TodoActivityAction.chainShiftConflict.feedFilterTitle).tag(TodoActivityAction.chainShiftConflict)
                Text(TodoActivityAction.memberAnchorRecalculated.feedFilterTitle)
                    .tag(TodoActivityAction.memberAnchorRecalculated)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("activity-action-filter")

            HStack {
                DatePicker(
                    AppStrings.localized("activity.date.from", defaultValue: "From"),
                    selection: $startDate,
                    displayedComponents: .date
                )
                    .accessibilityIdentifier("activity-start-date")
                DatePicker(
                    AppStrings.localized("activity.date.to", defaultValue: "To"),
                    selection: $endDate,
                    displayedComponents: .date
                )
                    .accessibilityIdentifier("activity-end-date")
            }
        }
        .padding()
        .background(Color(.systemGroupedBackground))
        .onChange(of: startDate) { _, _ in reload() }
        .onChange(of: endDate) { _, _ in reload() }
    }

    @ViewBuilder
    private var content: some View {
        if store.isActivityFeedLoading && store.activityFeed.isEmpty {
            ProgressView(AppStrings.localized("activity.loading", defaultValue: "Loading activity…"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("activity-loading")
        } else if let feedError = store.activityFeedError {
            ActivityFeedErrorView(message: feedError) { reload() }
        } else if filteredActivities.isEmpty {
            ContentUnavailableView(
                AppStrings.localized("activity.empty.title", defaultValue: "No matching activity"),
                systemImage: "clock.arrow.circlepath",
                description: Text(
                    AppStrings.localized(
                        "activity.empty.description",
                        defaultValue: "Try a different date range or action filter."
                    )
                )
            )
            .accessibilityIdentifier("activity-empty")
        } else {
            List(filteredActivities) { activity in
                ActivityFeedRow(activity: activity) { todo in
                    scheduleEditTodo = todo
                }
            }
            .accessibilityIdentifier("activity-list")
        }
    }

    private func reload() {
        loadTask?.cancel()
        loadTask = Task { await load() }
    }

    private func load() async {
        guard !Task.isCancelled else { return }
        await store.loadActivityFeed(startDate: startDate, endDate: ActivityFeedDateRange.endOfDay(endDate))
    }
}

private struct ActivityFeedRow: View {
    @Environment(FamilyDataStore.self) private var store
    let activity: TodoActivity
    let onScheduleEdit: (Todo) -> Void

    private var primarySnapshot: TodoSnapshot? {
        activity.afterSnapshot.first ?? activity.beforeSnapshot.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(activity.action.feedTitle)
                    .font(.headline)
                Spacer()
                Text(activity.createdAt, style: .date)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let title = primarySnapshot?.title {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
            }
            if let occurrenceText {
                Text(occurrenceText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let summary = activity.recalculationSummary {
                Text(recalculationSummaryText(summary))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !activity.beforeSnapshot.isEmpty || !activity.afterSnapshot.isEmpty {
                    Text(recalculationDetailText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if activity.action == .memberAnchorRecalculated,
               let changedTodo {
                Button(
                    AppStrings.localized(
                        "activity.recalculation.review",
                        defaultValue: "Review schedule changes"
                    )
                ) {
                    onScheduleEdit(changedTodo)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("activity-recalculation-review-\(activity.id)")
            }
            HStack(spacing: 8) {
                Text(
                    String(
                        format: AppStrings.localized("activity.by_actor", defaultValue: "By %@"),
                        actorDisplayName
                    )
                )
                Text("•")
                Text(guideDisplayText)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("activity-row-\(activity.id)")
    }

    private var actorDisplayName: String {
        if let actorName = nonBlank(activity.actorName) {
            return actorName
        }
        guard let actorMemberId = activity.actorMemberId,
              actorMemberId.lowercased() != "system" else {
            return AppStrings.localized("activity.actor.system", defaultValue: "System")
        }
        guard let member = store.membersById[actorMemberId] else {
            return AppStrings.localized("activity.actor.unknown", defaultValue: "unknown")
        }
        return nonBlank(member.name)
            ?? AppStrings.localized("activity.actor.parent", defaultValue: "Parent")
    }

    private func nonBlank(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private func recalculationSummaryText(_ summary: TodoActivityRecalculationSummary) -> String {
        String(
            format: AppStrings.localized(
                "activity.recalculation.summary",
                defaultValue: "%d changed · %d unchanged · %d skipped"
            ),
            summary.changedCount,
            summary.noopCount,
            summary.skippedCount
        )
    }

    private var recalculationDetailText: String {
        let afterById = Dictionary(uniqueKeysWithValues: activity.afterSnapshot.map { ($0.todoId, $0) })
        return activity.beforeSnapshot.prefix(3).compactMap { before -> String? in
            guard let after = afterById[before.todoId] else { return nil }
            return "\(before.title): \(before.windowStart)–\(before.windowEnd) → " +
                "\(after.windowStart)–\(after.windowEnd)"
        }.joined(separator: "\n")
    }
    private var occurrenceText: String? {
        guard let snapshot = primarySnapshot else { return nil }
        let values = [snapshot.subjectName, snapshot.completerName, snapshot.occurredOn]
            .compactMap { $0 }
        return values.isEmpty ? nil : values.joined(separator: " · ")
    }
    private var changedTodo: Todo? {
        let changedIds = activity.afterSnapshot.map(\.todoId) + activity.targetTodoIds
        return changedIds.lazy.compactMap { id in
            store.todos.first { $0.id == id }
        }.first
    }

    private var guideDisplayText: String {
        if let guideId = primarySnapshot?.guideId {
            let title = store.availableGuides.first { $0.id == guideId }?.displayTitle ?? guideId
            if let version = primarySnapshot?.guideVersion {
                return String(
                    format: AppStrings.localized("activity.guide.version", defaultValue: "%@ v%d"),
                    title,
                    version
                )
            }
            return title
        }
        return activity.targetTodoIds.joined(separator: ", ")
    }
}

private enum ActivityFeedDateRange {
    static func currentMonthStart(calendar: Calendar = .current, now: Date = Date()) -> Date {
        let components = calendar.dateComponents([.year, .month], from: now)
        return calendar.date(from: components) ?? calendar.startOfDay(for: now)
    }

    static func currentMonthEnd(calendar: Calendar = .current, now: Date = Date()) -> Date {
        let start = currentMonthStart(calendar: calendar, now: now)
        guard let nextMonth = calendar.date(byAdding: .month, value: 1, to: start),
              let end = calendar.date(byAdding: .day, value: -1, to: nextMonth) else {
            return now
        }
        return end
    }

    static func endOfDay(_ date: Date, calendar: Calendar = .current) -> Date {
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) else {
            return date
        }
        return nextDay.addingTimeInterval(-1)
    }
}

private extension TodoActivityAction {
    var feedTitle: String {
        switch self {
        case .todoDone:
            return AppStrings.localized("activity.feed.todo_done", defaultValue: "Todo done")
        case .todoShifted:
            return AppStrings.localized("activity.feed.todo_shifted", defaultValue: "Todo shifted")
        case .guideUpgradeApplied:
            return AppStrings.localized(
                "activity.feed.guide_upgrade_applied",
                defaultValue: "Guide update applied"
            )
        case .chainShiftConflict:
            return AppStrings.localized("activity.feed.chain_shift_conflict", defaultValue: "Shift conflict")
        case .memberAnchorRecalculated:
            return AppStrings.localized(
                "activity.feed.member_anchor_recalculated",
                defaultValue: "Schedule recalculated"
            )
        default:
            return rawValue
        }
    }

    var feedFilterTitle: String {
        switch self {
        case .todoDone:
            return AppStrings.localized("activity.filter.done", defaultValue: "Done")
        case .todoShifted:
            return AppStrings.localized("activity.filter.shifted", defaultValue: "Shifted")
        case .guideUpgradeApplied:
            return AppStrings.localized("activity.filter.guide_update", defaultValue: "Guide Update")
        case .chainShiftConflict:
            return AppStrings.localized("activity.filter.conflict", defaultValue: "Conflict")
        case .memberAnchorRecalculated:
            return AppStrings.localized("activity.filter.recalculated", defaultValue: "Recalculated")
        default:
            return rawValue
        }
    }
}
