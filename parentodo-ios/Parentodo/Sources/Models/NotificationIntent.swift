import Foundation

enum NotificationTodoAction: String, Hashable, Sendable {
    case open
    case done
}

enum NotificationDestination: Hashable, Sendable {
    case home
    case todo(id: String, action: NotificationTodoAction)
}

struct NotificationIntent: Identifiable, Equatable, Sendable {
    let id = UUID()
    let requestIdentifier: String
    let userId: String
    let familyId: String
    let destination: NotificationDestination
}

@Observable @MainActor
final class NotificationResponseInbox {
    static let shared = NotificationResponseInbox()

    private var pending: [NotificationIntent] = []
    private var delivered: [NotificationIntent] = []
    private(set) var readyIntent: NotificationIntent?
    private(set) var revision = 0
    private var presentations: Set<UUID> = []
    var hasActivePresentation: Bool { !presentations.isEmpty }

    func beginPresentation(_ id: UUID) { presentations.insert(id) }
    func endPresentation(_ id: UUID) { presentations.remove(id) }

    func enqueue(_ intent: NotificationIntent) {
        guard !(pending + delivered).contains(where: {
            $0.requestIdentifier == intent.requestIdentifier
                && $0.userId == intent.userId && $0.familyId == intent.familyId
                && $0.destination == intent.destination
        }) else { return }
        pending.append(intent)
        revision += 1
    }

    func prepare(for session: NotificationSession, todos: [Todo]) {
        pending.removeAll { intent in
            guard intent.userId == session.userId, intent.familyId == session.familyId else { return true }
            if case let .todo(id, .done) = intent.destination,
               let todo = todos.first(where: { $0.id == id }) {
                if !todo.status.isActive {
                    delivered.append(intent)
                    return true
                }
                return false
            }
            return false
        }
        readyIntent = pending.first { intent in
            switch intent.destination {
            case .home:
                return true
            case .todo(let id, _):
                return todos.contains { $0.id == id && !$0.status.isRemoved }
            }
        }
    }

    func acknowledge(_ id: UUID) {
        delivered.append(contentsOf: pending.filter { $0.id == id })
        pending.removeAll { $0.id == id }
        if readyIntent?.id == id { readyIntent = nil }
        revision += 1
    }

    func reset() {
        pending = []
        delivered = []
        readyIntent = nil
        revision += 1
    }
}
