import Foundation
import Observation

struct HomeNotificationDeliveryKey: Hashable {
    let intentID: UUID?
    let todosRevision: Int
    let blocked: Bool
    let expandedTodoID: String?
}

@Observable @MainActor
final class HomeNotificationViewModel {
    var sheetIsPresented = false
    var scrolledIntentID: UUID?
    var targetTodoID: String?
    var completionIntentID: UUID?

    func target(
        for intent: NotificationIntent?, store: FamilyDataStore, userID: String?, blocked: Bool
    ) -> Todo? {
        guard let intent, canDeliver(intent, store: store, userID: userID, blocked: blocked),
              case .todo(let id, _) = intent.destination else { return nil }
        return store.todos.first { $0.id == id && !$0.status.isRemoved }
    }

    func canDeliver(
        _ intent: NotificationIntent, store: FamilyDataStore, userID: String?, blocked: Bool
    ) -> Bool {
        !blocked && store.isLoaded && intent.userId == userID && intent.userId == store.currentUserId
            && intent.familyId == store.familyId
    }

    func dedicatedTodo(in store: FamilyDataStore) -> Todo? {
        store.todos.first { $0.id == targetTodoID && $0.status != .pending && !$0.status.isRemoved }
    }

    func rowID(for todo: Todo) -> String {
        let prefix = todo.status == .pending
            ? TimeCategory.from(windowStart: todo.windowStart, windowEnd: todo.windowEnd).id
            : "notification"
        let section = prefix == TimeCategory.reschedule.id ? "reschedule" : prefix
        return "\(section):\(todo.renderIdentity)"
    }
}
