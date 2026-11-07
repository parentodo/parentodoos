import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Parentodo

@Suite("Mounted notification delivery", .serialized) @MainActor
struct NotificationRoutingRenderTests {
    @Test("An Open response switches the actual MainTabView from another tab to Home", ProcessWideStateSerialized())
    func openFromAnotherTab() async throws {
        let fixture = Fixture()
        fixture.store.selectedFilterMemberIds = ["hidden-member"]
        fixture.showMain()
        defer { fixture.close() }
        try await waitUntil { fixture.tabController != nil }
        let tabs = try #require(fixture.tabController)
        tabs.selectedIndex = 3
        let selected = try #require(tabs.selectedViewController)
        tabs.delegate?.tabBarController?(tabs, didSelect: selected)
        await Task.yield()
        #expect(tabs.selectedIndex == 3)
        fixture.enqueue(.open)
        try await waitUntil { fixture.inbox.readyIntent == nil && tabs.selectedIndex == 0 }
        #expect(!fixture.store.hasHomeFilters)
        #expect(!fixture.repo.toggleCalled)
    }

    @Test("Open reaches a filtered overdue Todo before acknowledgement", ProcessWideStateSerialized())
    func openHiddenTodo() async throws {
        let fixture = Fixture()
        fixture.store.selectedFilterMemberIds = ["hidden-member"]
        fixture.enqueue(.open)
        fixture.show()
        defer { fixture.close() }
        try await waitUntil { fixture.inbox.readyIntent == nil }
        #expect(!fixture.store.hasHomeFilters)
        #expect(!fixture.repo.toggleCalled)
    }

    @Test("Open can display an already-completed Todo without undoing it", ProcessWideStateSerialized())
    func openCompletedTodo() async throws {
        let fixture = Fixture(status: .done)
        fixture.enqueue(.open)
        fixture.show()
        defer { fixture.close() }
        try await waitUntil { fixture.inbox.readyIntent == nil }
        #expect(fixture.store.todos.first?.status == .done)
        #expect(!fixture.repo.toggleCalled)
    }

    @Test("aggregate Open waits for the completion sheet to dismiss", ProcessWideStateSerialized())
    func aggregateOpenWaitsForModal() async throws {
        let fixture = Fixture()
        fixture.enqueue(.done)
        fixture.show()
        defer { fixture.close() }
        try await waitUntil { fixture.inbox.readyIntent == nil }
        fixture.inbox.enqueue(NotificationIntent(
            requestIdentifier: "aggregate", userId: "user", familyId: "family", destination: .home
        ))
        fixture.inbox.prepare(
            for: NotificationSession(userId: "user", familyId: "family", generation: 1), todos: fixture.store.todos
        )
        let aggregateID = try #require(fixture.inbox.readyIntent?.id)
        await Task.yield()
        #expect(fixture.inbox.readyIntent?.id == aggregateID)
        fixture.host?.dismiss(animated: false)
        try await waitUntil { fixture.inbox.readyIntent == nil }
    }

    @Test("Done presents the existing completion-date sheet and defers the next response", ProcessWideStateSerialized())
    func doneAndQueuedOpen() async throws {
        let fixture = Fixture()
        fixture.enqueue(.done)
        fixture.show()
        defer { fixture.close() }
        try await waitUntil { fixture.inbox.readyIntent == nil }
        #expect(fixture.host?.presentedViewController != nil)
        #expect(!fixture.repo.toggleCalled)
        #expect(fixture.store.todos.first?.status == .pending)
        fixture.enqueue(.open)
        let nextID = fixture.inbox.readyIntent?.id
        try #require(nextID != nil)
        await Task.yield()
        #expect(fixture.inbox.readyIntent?.id == nextID)
        fixture.host?.dismiss(animated: false)
        try await waitUntil { fixture.inbox.readyIntent == nil }
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition(), "Mounted UI did not deliver the notification before the deadline")
    }
}

@MainActor
private final class Fixture {
    let repo = MockTodoRepository()
    let store: FamilyDataStore
    let state = AppState()
    let inbox = NotificationResponseInbox()
    let window: UIWindow
    var host: UIViewController?

    init(status: TodoStatus = .pending) {
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = scene.coordinateSpace.bounds
        } else {
            window = UIWindow(frame: UIScreen.main.bounds)
        }
        store = FamilyDataStore(todoRepo: repo, familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())
        store.familyId = "family"
        store.currentUserId = "user"
        store.isLoaded = true
        state.currentUserUID = "user"
        state.currentFlow = .main
        store.todos = [Todo(
            id: "target", title: "Notification target", sortOrder: 0,
            windowStart: "2020-01-01", windowEnd: "2020-01-02", precision: .day,
            dueAt: nil, memo: nil, status: status, completedAt: nil, taskType: nil, createdAt: nil
        )]
    }

    func enqueue(_ action: NotificationTodoAction) {
        inbox.enqueue(NotificationIntent(
            requestIdentifier: "request-\(action.rawValue)", userId: "user", familyId: "family",
            destination: .todo(id: "target", action: action)
        ))
        inbox.prepare(for: NotificationSession(userId: "user", familyId: "family", generation: 1), todos: store.todos)
    }

    func show() {
        let view = HomeView(showNewTodo: .constant(false), showFilter: .constant(false))
            .environment(store).environment(state).environment(inbox)
        let controller = UIHostingController(rootView: view)
        host = controller
        window.rootViewController = controller
        window.makeKeyAndVisible()
    }

    func showMain() {
        let view = MainTabView(
            authRepository: MockAuthRepository(), familyRepository: MockFamilyRepository(),
            userRepository: MockUserRepository()
        )
        .environment(store).environment(state).environment(inbox)
        .environment(RescheduleCoordinator(notificationCenter: MockNotificationCenter()))
        let controller = UIHostingController(rootView: view)
        host = controller
        window.rootViewController = controller
        window.makeKeyAndVisible()
    }

    var tabController: UITabBarController? { findTabController(in: host) }

    private func findTabController(in controller: UIViewController?) -> UITabBarController? {
        guard let controller else { return nil }
        if let tabs = controller as? UITabBarController { return tabs }
        return controller.children.compactMap { findTabController(in: $0) }.first
    }

    func close() {
        host?.dismiss(animated: false)
        window.isHidden = true
        window.rootViewController = nil
        host = nil
    }
}
