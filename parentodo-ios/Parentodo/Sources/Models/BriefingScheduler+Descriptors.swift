import Foundation

// MARK: - Briefing Descriptor Context

struct BriefingDescriptorRequest {
    let track2Todos: [Todo]
    let today: Date
    let briefingConfig: BriefingConfig
    let displayConfig: BriefingDisplayConfig
}

struct BriefingContentContext {
    let window: BriefingWindow
    let pending: [Todo]
    let allDone: Bool
    let displayConfig: BriefingDisplayConfig
}

extension BriefingScheduler {
    static func descriptor(
        for window: BriefingWindow,
        request: BriefingDescriptorRequest
    ) -> NotificationDescriptor? {
        let windowTodos = Self.todos(in: window, request: request)
        guard !windowTodos.isEmpty else { return nil }

        let windowConfig = request.briefingConfig.windowConfig(for: window)
        guard windowConfig.enabled else {
            return nil
        }

        let exposedTodos = Self.exposedTodos(
            from: windowTodos,
            today: request.today
        )
        guard !exposedTodos.isEmpty else {
            return nil
        }

        let pending = exposedTodos.filter { $0.status.isActive }
        let allDone = pending.isEmpty && !windowTodos.isEmpty
        let content = Self.buildContent(
            context: BriefingContentContext(
                window: window,
                pending: pending,
                allDone: allDone,
                displayConfig: request.displayConfig
            )
        )
        let triggerDate = Self.triggerTime(
            for: window,
            today: request.today,
            windowConfig: windowConfig
        )
        return Self.notificationDescriptor(
            window: window,
            content: content,
            triggerDate: triggerDate,
            allDone: allDone
        )
    }

    static func todos(
        in window: BriefingWindow,
        request: BriefingDescriptorRequest
    ) -> [Todo] {
        request.track2Todos.filter {
            Self.assignBriefingWindow(todo: $0, today: request.today) == window
        }
    }
    static func exposedTodos(
        from windowTodos: [Todo],
        today: Date
    ) -> [Todo] {
        windowTodos.filter { todo in
            let dates = Self.exposureDates(todo: todo)
            guard dates.count >= 3 else {
                return true
            }
            return Self.shouldExpose(todo: todo, today: today)
        }
    }

    static func notificationDescriptor(
        window: BriefingWindow,
        content: BriefingContent,
        triggerDate: Date,
        allDone: Bool
    ) -> NotificationDescriptor {
        let alertType = "briefing_\(window.rawValue)"
        return NotificationDescriptor(
            identifier: "briefing_\(window.rawValue)_repeating",
            title: content.title,
            body: content.body,
            triggerDate: triggerDate,
            cadence: .once,
            priority: allDone ? .low : .medium,
            categoryIdentifier: "briefingCategory",
            userInfo: [
                "window": window.rawValue,
                "alertType": alertType
            ]
        )
    }

    static func buildContent(
        context: BriefingContentContext
    ) -> BriefingContent {
        if context.allDone {
            return BriefingContent(
                window: context.window,
                title: Self.congratulatoryTitle(for: context.window),
                body: String(
                    localized: "notification.briefing.done.body",
                    defaultValue: "Great job keeping up.",
                    table: "Todos",
                    bundle: NotificationText.bundle
                ),
                kind: .congratulatory
            )
        }

        let pendingCount = context.pending.count
        let title = Self.pendingTitle(window: context.window, count: pendingCount)
        let preview = context.pending.prefix(context.displayConfig.maxPreviewItems)
            .map { "• \($0.title)" }
            .joined(separator: "\n")
        let suffix = pendingCount > context.displayConfig.maxPreviewItems
            ? "\n" + String(
                localized: "notification.briefing.more",
                defaultValue: "+\(pendingCount - context.displayConfig.maxPreviewItems) more",
                table: "Todos",
                bundle: NotificationText.bundle
            )
            : ""

        return BriefingContent(
            window: context.window,
            title: title,
            body: preview + suffix,
            kind: .regular
        )
    }

    static func congratulatoryTitle(for window: BriefingWindow) -> String {
        switch window {
        case .today:
            return String(
                localized: "notification.briefing.done.today.title",
                defaultValue: "Today's tasks — all done!",
                table: "Todos",
                bundle: NotificationText.bundle
            )
        case .thisWeek:
            return String(
                localized: "notification.briefing.done.this_week.title",
                defaultValue: "This week's tasks — all done!",
                table: "Todos",
                bundle: NotificationText.bundle
            )
        case .nextWeek:
            return String(
                localized: "notification.briefing.done.next_week.title",
                defaultValue: "Next week's tasks — looking great!",
                table: "Todos",
                bundle: NotificationText.bundle
            )
        case .withinAMonth:
            return String(
                localized: "notification.briefing.done.this_month.title",
                defaultValue: "This month's tasks — all done!",
                table: "Todos",
                bundle: NotificationText.bundle
            )
        }
    }

    static func windowLabel(for window: BriefingWindow) -> String {
        switch window {
        case .today:
            return String(
                localized: "notification.briefing.window.today",
                defaultValue: "Today",
                table: "Todos",
                bundle: NotificationText.bundle
            )
        case .thisWeek:
            return String(
                localized: "notification.briefing.window.this_week",
                defaultValue: "This week",
                table: "Todos",
                bundle: NotificationText.bundle
            )
        case .nextWeek:
            return String(
                localized: "notification.briefing.window.next_week",
                defaultValue: "Next week",
                table: "Todos",
                bundle: NotificationText.bundle
            )
        case .withinAMonth:
            return String(
                localized: "notification.briefing.window.coming_up",
                defaultValue: "Coming up",
                table: "Todos",
                bundle: NotificationText.bundle
            )
        }
    }

    static func pendingTitle(window: BriefingWindow, count: Int) -> String {
        let label = Self.windowLabel(for: window)
        if count == 1 {
            return String(
                localized: "notification.briefing.pending.one",
                defaultValue: "\(label): \(count) task pending",
                table: "Todos",
                bundle: NotificationText.bundle
            )
        }
        return String(
            localized: "notification.briefing.pending.other",
            defaultValue: "\(label): \(count) tasks pending",
            table: "Todos",
            bundle: NotificationText.bundle
        )
    }
}
