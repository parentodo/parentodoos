#if DEBUG
import SwiftUI
import UserNotifications

struct DebugNotificationsView: View {
    @State private var notifications: [NotificationInfo] = []
    @State private var isLoading = true

    var body: some View {
        List {
            if isLoading {
                ProgressView("Loading...")
            } else if notifications.isEmpty {
                Text("No scheduled notifications")
                    .foregroundStyle(.secondary)
            } else {
                Section("Pending: \(notifications.count) / 64") {
                    ForEach(notifications) { info in
                        VStack(alignment: .leading, spacing: 4) {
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
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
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
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .navigationTitle("Notifications")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Refresh") {
                    Task { await loadNotifications() }
                }
            }
        }
        .task { await loadNotifications() }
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
        if let calTrigger = request.trigger as? UNCalendarNotificationTrigger {
            self.repeats = calTrigger.repeats
            let dc = calTrigger.dateComponents
            var parts: [String] = []
            if let m = dc.month { parts.append("M:\(m)") }
            if let d = dc.day { parts.append("D:\(d)") }
            if let wd = dc.weekday { parts.append("WD:\(wd)") }
            if let h = dc.hour { parts.append("\(h):\(String(format: "%02d", dc.minute ?? 0))") }
            self.triggerDescription = parts.joined(separator: " ")
        } else if let intTrigger = request.trigger as? UNTimeIntervalNotificationTrigger {
            self.repeats = intTrigger.repeats
            self.triggerDescription = "in \(Int(intTrigger.timeInterval))s"
        } else {
            self.repeats = false
            self.triggerDescription = nil
        }
    }
}

#Preview {
    NavigationStack {
        DebugNotificationsView()
    }
}
#endif
