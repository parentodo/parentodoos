import Foundation
import Testing
@testable import Parentodo

@Suite("Notification response readiness")
@MainActor
struct NotificationInboxTests {
    private let session = NotificationSession(userId: "user", familyId: "family", generation: 1)

    private func todo(status: TodoStatus = .pending) -> Todo {
        Todo(
            id: "todo", guideId: "guide", title: "Todo", sortOrder: 0,
            windowStart: "2026-04-01", windowEnd: "2026-04-30", precision: .month,
            dueAt: nil, memo: nil, status: status, completedAt: nil,
            taskType: .hardLegalDeadline, createdAt: nil
        )
    }

    private func intent(action: NotificationTodoAction = .open, user: String = "user") -> NotificationIntent {
        NotificationIntent(
            requestIdentifier: "request", userId: user, familyId: "family",
            destination: .todo(id: "todo", action: action)
        )
    }

    @Test("Cold-start response waits for the Todo and survives duplicate callbacks")
    func delayedTodo() throws {
        let inbox = NotificationResponseInbox()
        let route = intent()
        inbox.enqueue(route)
        inbox.enqueue(intent())
        #expect(inbox.readyIntent == nil)
        inbox.prepare(for: session, todos: [])
        #expect(inbox.readyIntent == nil)
        inbox.prepare(for: session, todos: [todo()])
        #expect(inbox.readyIntent?.id == route.id)
        inbox.acknowledge(try #require(inbox.readyIntent?.id))
        inbox.prepare(for: session, todos: [todo()])
        #expect(inbox.readyIntent == nil)
    }

    @Test("Wrong-user or wrong-family response never becomes ready")
    func wrongScope() {
        for next in [
            NotificationSession(userId: "other", familyId: "family", generation: 2),
            NotificationSession(userId: "user", familyId: "otherFamily", generation: 2)
        ] {
            let inbox = NotificationResponseInbox()
            inbox.enqueue(intent())
            inbox.prepare(for: next, todos: [todo()])
            #expect(inbox.readyIntent == nil)
            inbox.prepare(for: session, todos: [todo()])
            #expect(inbox.readyIntent == nil)
        }
    }

    @Test("Done on an already-completed Todo cannot become an undo route")
    func repeatedDone() {
        let inbox = NotificationResponseInbox()
        inbox.enqueue(intent(action: .done))
        inbox.prepare(for: session, todos: [todo(status: .done)])
        #expect(inbox.readyIntent == nil)
        inbox.enqueue(intent(action: .done))
        inbox.prepare(for: session, todos: [todo()])
        #expect(inbox.readyIntent == nil)
    }

    @Test("a delivered response stays deduplicated after acknowledgement")
    func duplicateAfterDelivery() {
        let inbox = NotificationResponseInbox()
        let route = intent()
        inbox.enqueue(route)
        inbox.prepare(for: session, todos: [todo()])
        inbox.acknowledge(route.id)
        inbox.enqueue(intent())
        inbox.prepare(for: session, todos: [todo()])
        #expect(inbox.readyIntent == nil)
    }

    @Test("Session reset discards an already-ready intent")
    func reset() {
        let inbox = NotificationResponseInbox()
        inbox.enqueue(intent())
        inbox.prepare(for: session, todos: [todo()])
        #expect(inbox.readyIntent != nil)
        inbox.reset()
        inbox.prepare(for: session, todos: [todo()])
        #expect(inbox.readyIntent == nil)
    }
}
