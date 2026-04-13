import Foundation
@testable import Parentodo

/// Mock implementation of NotificationScheduling for unit tests.
/// Single-threaded test use only.
final class MockNotificationCenter: NotificationScheduling, @unchecked Sendable {

    // Spy state
    var addedIdentifiers: [String] = []
    var removedIdentifiers: [String] = []
    var allRemoved = false
    var authorizationRequested = false
    var categoriesRegistered = false

    // Stubbable
    var stubbedAuthResult = true
    var stubbedIsAuthorized = true
    var addShouldThrow: Error?

    // swiftlint:disable:next function_parameter_count
    func addNotification(
        identifier: String,
        title: String,
        body: String,
        triggerDateComponents: DateComponents,
        repeats: Bool,
        categoryIdentifier: String,
        userInfo: [String: String],
        interruptionLevel: Int
    ) async throws {
        if let error = addShouldThrow { throw error }
        addedIdentifiers.append(identifier)
    }

    func removePendingNotifications(withIdentifiers identifiers: [String]) {
        removedIdentifiers.append(contentsOf: identifiers)
        addedIdentifiers.removeAll { identifiers.contains($0) }
    }

    func removeAllPendingNotifications() {
        allRemoved = true
        addedIdentifiers.removeAll()
    }

    func pendingNotificationCount() async -> Int {
        addedIdentifiers.count
    }

    func requestAuthorization() async throws -> Bool {
        authorizationRequested = true
        return stubbedAuthResult
    }

    func isAuthorized() async -> Bool {
        stubbedIsAuthorized
    }

    func registerCategories(_ categories: [[String: Any]]) {
        categoriesRegistered = true
    }

    // Test helpers
    func reset() {
        addedIdentifiers.removeAll()
        removedIdentifiers.removeAll()
        allRemoved = false
        authorizationRequested = false
        categoriesRegistered = false
    }

    var pendingCount: Int { addedIdentifiers.count }
}
