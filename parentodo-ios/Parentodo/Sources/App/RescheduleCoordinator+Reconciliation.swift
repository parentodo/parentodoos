import Foundation

private struct NotificationRequestIdentity: Equatable {
    let identifier: String
    let title: String
    let body: String
    let triggerDateComponents: DateComponents
    let repeats: Bool
    let categoryIdentifier: String
    let userInfo: [String: String]
    let interruptionLevel: Int

    init(request: NotificationSchedulingRequest) {
        identifier = request.identifier
        title = request.title
        body = request.body
        triggerDateComponents = request.triggerDateComponents
        repeats = request.repeats
        categoryIdentifier = request.categoryIdentifier
        userInfo = request.userInfo
        interruptionLevel = request.interruptionLevel
    }
}

@MainActor
private enum ScheduledNotificationRequestIdentities {
    static var values: [String: NotificationRequestIdentity] = [:]
}

private struct RescheduleReconciliationPlan {
    let stableIdentifiers: Set<String>
    let requestIdentities: [String: NotificationRequestIdentity]
    let requests: [NotificationSchedulingRequest]
    let identifiersToRemove: Set<String>
    let identifiersToAdd: Set<String>
}

extension RescheduleCoordinator {

    func reconcile(
        _ allocated: [NotificationDescriptor],
        using context: RescheduleCoordinatorContext
    ) async {
        let plan = Self.reconciliationPlan(for: allocated, using: context)
        removePendingNotifications(with: plan.identifiersToRemove)

        var committedIdentifiers = plan.stableIdentifiers
        for request in plan.requests where plan.identifiersToAdd.contains(request.identifier) {
            if await schedule(request) {
                committedIdentifiers.insert(request.identifier)
            }
        }

        Self.scheduledIdentifiers = committedIdentifiers
        ScheduledNotificationRequestIdentities.values = plan.requestIdentities.filter {
            committedIdentifiers.contains($0.key)
        }
    }

    @MainActor
    private static func reconciliationPlan(
        for allocated: [NotificationDescriptor],
        using context: RescheduleCoordinatorContext
    ) -> RescheduleReconciliationPlan {
        if scheduledIdentifiers.isEmpty {
            ScheduledNotificationRequestIdentities.values = [:]
        }

        let requests = allocated.compactMap { descriptor in
            notificationRequest(for: descriptor, context: context)
        }
        let requestIdentities = Dictionary(uniqueKeysWithValues: requests.map { request in
            (request.identifier, NotificationRequestIdentity(request: request))
        })
        let identifiers = Set(requestIdentities.keys)
        let stableIdentifiers = Set(identifiers.filter { identifier in
            scheduledIdentifiers.contains(identifier)
                && ScheduledNotificationRequestIdentities.values[identifier]
                    == requestIdentities[identifier]
        })
        let changed = scheduledIdentifiers
            .intersection(identifiers)
            .subtracting(stableIdentifiers)
        let identifiersToRemove = scheduledIdentifiers
            .subtracting(identifiers)
            .union(changed)
        let identifiersToAdd = identifiers.subtracting(stableIdentifiers)
        return RescheduleReconciliationPlan(
            stableIdentifiers: stableIdentifiers,
            requestIdentities: requestIdentities,
            requests: requests,
            identifiersToRemove: identifiersToRemove,
            identifiersToAdd: identifiersToAdd
        )
    }

    private func removePendingNotifications(with identifiers: Set<String>) {
        guard !identifiers.isEmpty else { return }
        notificationCenter.removePendingNotifications(withIdentifiers: Array(identifiers))
    }

    private static func notificationRequest(
        for descriptor: NotificationDescriptor,
        context: RescheduleCoordinatorContext
    ) -> NotificationSchedulingRequest? {
        guard let triggerDateComponents = triggerDateComponents(for: descriptor) else {
            return nil
        }
        return NotificationSchedulingRequest(
            identifier: descriptor.identifier,
            title: descriptor.title,
            body: enrichedBody(for: descriptor, context: context),
            triggerDateComponents: triggerDateComponents,
            repeats: descriptor.repeats,
            categoryIdentifier: descriptor.categoryIdentifier,
            userInfo: descriptor.userInfo,
            interruptionLevel: descriptor.priority.rawValue
        )
    }

    private func schedule(_ request: NotificationSchedulingRequest) async -> Bool {
        do {
            try await notificationCenter.addNotification(request)
            return true
        } catch {
            CrashLogger.recordError(error, context: [
                "action": "addNotification",
                "notificationIdentifier": request.identifier
            ])
            return false
        }
    }

    private static func triggerDateComponents(
        for descriptor: NotificationDescriptor
    ) -> DateComponents? {
        guard !descriptor.repeats else {
            return repeatingDateComponents(for: descriptor)
        }
        guard descriptor.triggerDate >= Date() else { return nil }
        return Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: descriptor.triggerDate
        )
    }

    private static func repeatingDateComponents(
        for descriptor: NotificationDescriptor
    ) -> DateComponents {
        let isDaily = descriptor.identifier.contains("briefing_today")
            || descriptor.identifier.contains("_initial_")
        let components: Set<Calendar.Component> = isDaily
            ? [.hour, .minute]
            : [.weekday, .hour, .minute]
        return Calendar.current.dateComponents(components, from: descriptor.triggerDate)
    }

    private static func enrichedBody(
        for descriptor: NotificationDescriptor,
        context: RescheduleCoordinatorContext
    ) -> String {
        guard let todoId = descriptor.userInfo["todoId"],
              let todo = context.openTodos.first(where: { $0.id == todoId }),
              let memberId = todo.subjectMemberId,
              let member = context.members.first(where: { $0.id == memberId }) else {
            return descriptor.body
        }
        return "[\(member.name)] \(descriptor.body)"
    }

}
