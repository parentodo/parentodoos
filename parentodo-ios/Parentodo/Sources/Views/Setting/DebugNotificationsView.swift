#if DEBUG
import SwiftUI
import UserNotifications

struct DebugNotificationsView: View {
    @State private var notifications: [NotificationInfo] = []
    @State private var isLoading = true

    var body: some View {
        List {
            notificationContent
        }
        .navigationTitle("Notifications")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Refresh") {
                    Task { await loadNotifications() }
                }
                .accessibilityIdentifier("setting-debug-notifications-refresh")
            }
        }
        .task { await loadNotifications() }
    }

    @ViewBuilder
    private var notificationContent: some View {
        if isLoading {
            ProgressView("Loading...")
        } else if notifications.isEmpty {
            Text("No scheduled notifications")
                .foregroundStyle(.secondary)
        } else {
            notificationSection
        }
    }

    private var notificationSection: some View {
        Section("Pending: \(notifications.count) / 64") {
            ForEach(notifications) { info in
                DebugNotificationRow(info: info)
            }
        }
    }

    private func loadNotifications() async {
        isLoading = true
        let requests = await UNUserNotificationCenter
            .current()
            .pendingNotificationRequests()

        notifications = requests
            .map { NotificationInfo(from: $0) }
            .sorted { $0.identifier < $1.identifier }
        isLoading = false
    }
}
private struct DebugNotificationRow: View {
    let info: NotificationInfo

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space4) {
            Text(info.identifier)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
            Text(info.title)
                .font(.subheadline.bold())
            if !info.body.isEmpty {
                Text(info.body)
                    .font(.caption)
                    .lineLimit(2)
            }
            HStack {
                if let trigger = info.triggerDescription {
                    Text(trigger)
                        .font(.caption2)
                        .foregroundStyle(.blue)
                }
                if !info.categoryIdentifier.isEmpty {
                    Text(info.categoryIdentifier)
                        .font(.caption2)
                        .padding(.horizontal, DSSpacing.space6)
                        .padding(.vertical, DSSpacing.space2)
                        .background(.gray.opacity(0.2))
                        .clipShape(Capsule())
                }
                if info.repeats {
                    Text("repeats")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, DSSpacing.space2)
    }
}

private struct NotificationInfo: Identifiable {
    let id: String
    let identifier: String
    let title: String
    let body: String
    let categoryIdentifier: String
    let repeats: Bool
    let triggerDescription: String?

    init(from request: UNNotificationRequest) {
        self.id = request.identifier
        self.identifier = request.identifier
        self.title = request.content.title
        self.body = request.content.body
        self.categoryIdentifier = request.content.categoryIdentifier
        if let calendarTrigger = request.trigger as? UNCalendarNotificationTrigger {
            self.repeats = calendarTrigger.repeats
            self.triggerDescription = Self.calendarTriggerDescription(for: calendarTrigger)
        } else if let intervalTrigger = request.trigger as? UNTimeIntervalNotificationTrigger {
            self.repeats = intervalTrigger.repeats
            self.triggerDescription = "in \(Int(intervalTrigger.timeInterval))s"
        } else {
            self.repeats = false
            self.triggerDescription = nil
        }
    }

    private static func calendarTriggerDescription(
        for trigger: UNCalendarNotificationTrigger
    ) -> String {
        let components = trigger.dateComponents
        var parts: [String] = []
        if let month = components.month { parts.append("M:\(month)") }
        if let day = components.day { parts.append("D:\(day)") }
        if let weekday = components.weekday { parts.append("WD:\(weekday)") }
        if let hour = components.hour {
            parts.append("\(hour):\(String(format: "%02d", components.minute ?? 0))")
        }
        return parts.joined(separator: " ")
    }
}

#Preview {
    NavigationStack {
        DebugNotificationsView()
    }
}
#endif
