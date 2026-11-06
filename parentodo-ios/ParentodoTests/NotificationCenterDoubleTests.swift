import Testing
import Foundation
@testable import Parentodo

@Suite("MockNotificationCenter")
struct MockTests {
    @Test("Mock tracks added identifiers")
    func tracksAddedIdentifiers() async throws {
        let mock = MockNotificationCenter()
        try await mock.addNotification(
            NotificationSchedulingRequest(
                identifier: "abc",
                title: "Test",
                body: "Body",
                triggerDateComponents: DateComponents(hour: 9),
                repeats: false,
                categoryIdentifier: "cat",
                userInfo: [:],
                interruptionLevel: 2
            )
        )
        #expect(mock.addedIdentifiers.contains("abc"))
    }

    @Test("Mock tracks removal by identifiers")
    func tracksRemovedIdentifiers() async throws {
        let mock = MockNotificationCenter()
        try await mock.addNotification(
            NotificationSchedulingRequest(
                identifier: "id1",
                title: "T",
                body: "B",
                triggerDateComponents: DateComponents(hour: 9),
                repeats: false,
                categoryIdentifier: "c",
                userInfo: [:],
                interruptionLevel: 1
            )
        )
        try await mock.addNotification(
            NotificationSchedulingRequest(
                identifier: "id2",
                title: "T",
                body: "B",
                triggerDateComponents: DateComponents(hour: 9),
                repeats: false,
                categoryIdentifier: "c",
                userInfo: [:],
                interruptionLevel: 1
            )
        )
        mock.removePendingNotifications(withIdentifiers: ["id1"])
        #expect(mock.removedIdentifiers.contains("id1"))
        #expect(!mock.addedIdentifiers.contains("id1"))
        #expect(mock.addedIdentifiers.contains("id2"))
    }

    @Test("Mock removeAll clears and sets flag")
    func tracksRemoveAll() {
        let mock = MockNotificationCenter()
        mock.removeAllPendingNotifications()
        #expect(mock.allRemoved == true)
        #expect(mock.addedIdentifiers.isEmpty)
    }

    @Test("Mock reset clears all spy state")
    func resetClearsSpy() async throws {
        let mock = MockNotificationCenter()
        try await mock.addNotification(
            NotificationSchedulingRequest(
                identifier: "x",
                title: "T",
                body: "B",
                triggerDateComponents: DateComponents(hour: 9),
                repeats: false,
                categoryIdentifier: "c",
                userInfo: [:],
                interruptionLevel: 1
            )
        )
        mock.removePendingNotifications(withIdentifiers: ["x"])
        mock.reset()
        #expect(mock.addedIdentifiers.isEmpty)
        #expect(mock.removedIdentifiers.isEmpty)
        #expect(mock.allRemoved == false)
    }

    @Test("Mock throws when addShouldThrow is set")
    func throwsOnDemand() async {
        let mock = MockNotificationCenter()
        struct FakeError: Error {}
        mock.addShouldThrow = FakeError()
        await #expect(throws: (any Error).self) {
            try await mock.addNotification(
                NotificationSchedulingRequest(
                    identifier: "fail",
                    title: "T",
                    body: "B",
                    triggerDateComponents: DateComponents(hour: 9),
                    repeats: false,
                    categoryIdentifier: "c",
                    userInfo: [:],
                    interruptionLevel: 1
                )
            )
        }
    }

}

@Suite("MockNotificationCenter.extended")
struct MockNotificationCenterExtendedTests {
    @Test("registerCategories sets categoriesRegistered flag")
    func setCategoriesSetsFlag() {
        let mock = MockNotificationCenter()
        #expect(mock.categoriesRegistered == false)
        mock.registerCategories([])
        #expect(mock.categoriesRegistered == true)
    }

    @Test("pendingNotificationCount returns count of added")
    func pendingCountReflectsAdds() async throws {
        let mock = MockNotificationCenter()
        try await mock.addNotification(
            NotificationSchedulingRequest(
                identifier: "x",
                title: "T",
                body: "B",
                triggerDateComponents: DateComponents(hour: 9),
                repeats: false,
                categoryIdentifier: "c",
                userInfo: [:],
                interruptionLevel: 1
            )
        )
        let count = await mock.pendingNotificationCount()
        #expect(count == 1)
    }

    @Test("requestAuthorization sets authorizationRequested and returns stub result")
    func requestAuthorizationSetsFlag() async throws {
        let mock = MockNotificationCenter()
        mock.stubbedAuthResult = false
        let granted = try await mock.requestAuthorization()
        #expect(mock.authorizationRequested == true)
        #expect(granted == false)
    }

    @Test("Multiple adds accumulate in addedIdentifiers")
    func multipleAddsAccumulate() async throws {
        let mock = MockNotificationCenter()
        for i in 1...3 {
            try await mock.addNotification(
                NotificationSchedulingRequest(
                    identifier: "id-\(i)",
                    title: "T",
                    body: "B",
                    triggerDateComponents: DateComponents(hour: 9),
                    repeats: false,
                    categoryIdentifier: "c",
                    userInfo: [:],
                    interruptionLevel: 1
                )
            )
        }
        #expect(mock.addedIdentifiers.count == 3)
        #expect(mock.pendingCount == 3)
    }

    @Test("removeAllPendingNotifications clears after multiple adds")
    func removeAllAfterMultipleAdds() async throws {
        let mock = MockNotificationCenter()
        for i in 1...3 {
            try await mock.addNotification(
                NotificationSchedulingRequest(
                    identifier: "id-\(i)",
                    title: "T",
                    body: "B",
                    triggerDateComponents: DateComponents(hour: 9),
                    repeats: false,
                    categoryIdentifier: "c",
                    userInfo: [:],
                    interruptionLevel: 1
                )
            )
        }
        mock.removeAllPendingNotifications()
        #expect(mock.addedIdentifiers.isEmpty)
        #expect(mock.allRemoved == true)
    }

}
