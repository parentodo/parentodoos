import SwiftUI

struct ActivityFeedView: View {
    @Environment(FamilyDataStore.self) private var store
    @State private var startDate = ActivityFeedDateRange.currentMonthStart()
    @State private var endDate = ActivityFeedDateRange.currentMonthEnd()
    @State private var actionFilter: TodoActivityAction = .todoDone
    @State private var loadTask: Task<Void, Never>?

    private var filteredActivities: [TodoActivity] {
        store.activityFeed.filter { $0.action == actionFilter }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filterPanel
                content
            }
            .navigationTitle("Activity")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Reload") { reload() }
                        .accessibilityIdentifier("activity-reload")
                }
            }
            .task { await load() }
        }
        .onDisappear {
            loadTask?.cancel()
        }
        .accessibilityIdentifier("activity-feed")
    }

    private var filterPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Action", selection: $actionFilter) {
                Text("Done").tag(TodoActivityAction.todoDone)
                Text("Shifted").tag(TodoActivityAction.todoShifted)
                Text("Guide Update").tag(TodoActivityAction.guideUpgradeApplied)
                Text("Conflict").tag(TodoActivityAction.chainShiftConflict)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("activity-action-filter")

            HStack {
                DatePicker("From", selection: $startDate, displayedComponents: .date)
                    .accessibilityIdentifier("activity-start-date")
                DatePicker("To", selection: $endDate, displayedComponents: .date)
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
            ProgressView("Loading activity…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("activity-loading")
        } else if filteredActivities.isEmpty {
            ContentUnavailableView(
                "No matching activity",
                systemImage: "clock.arrow.circlepath",
                description: Text("Try a different date range or action filter.")
            )
            .accessibilityIdentifier("activity-empty")
        } else {
            List(filteredActivities) { activity in
                ActivityFeedRow(activity: activity)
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
            HStack(spacing: 8) {
                Text("By \(actorDisplayName)")
                Text("•")
                Text(guideDisplayText)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("activity-row-\(activity.id)")
    }

    private var actorDisplayName: String {
        guard let actorMemberId = activity.actorMemberId else { return "unknown" }
        return store.membersById[actorMemberId]?.name ?? actorMemberId
    }

    private var guideDisplayText: String {
        if let guideId = primarySnapshot?.guideId {
            let title = store.availableGuides.first { $0.id == guideId }?.title ?? guideId
            if let version = primarySnapshot?.guideVersion {
                return "\(title) v\(version)"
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
            return "Todo done"
        case .todoShifted:
            return "Todo shifted"
        case .guideUpgradeApplied:
            return "Guide update applied"
        case .chainShiftConflict:
            return "Shift conflict"
        default:
            return rawValue
        }
    }
}
