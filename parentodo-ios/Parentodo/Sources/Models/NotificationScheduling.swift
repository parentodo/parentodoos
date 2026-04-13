import Foundation
@preconcurrency import UserNotifications

// MARK: - Notification Scheduling Protocol

/// Protocol abstracting UNUserNotificationCenter for testability.
/// Production code uses `UNUserNotificationCenter.current()` via conformance.
/// Tests use `MockNotificationCenter`.
protocol NotificationScheduling: Sendable {
    func add(_ request: UNNotificationRequest) async throws
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
    func removeAllPendingNotificationRequests()
    func pendingNotificationRequests() async -> [UNNotificationRequest]
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
    func notificationSettings() async -> UNNotificationSettings
    func setNotificationCategories(_ categories: Set<UNNotificationCategory>)
}

extension UNUserNotificationCenter: NotificationScheduling {}

// MARK: - Background Task Scheduling Protocol

/// Protocol abstracting BGTaskScheduler for testability.
protocol BackgroundTaskScheduling: Sendable {
    func register(forTaskWithIdentifier identifier: String, using queue: DispatchQueue?, launchHandler: @escaping @Sendable (Any) -> Void) -> Bool
    func submit(_ taskRequest: Any) throws
}

// MARK: - Mock Notification Center (for tests)

/// Mock implementation of NotificationScheduling for unit tests.
/// Single-threaded test use only — not thread-safe by design.
final class MockNotificationCenter: NotificationScheduling, @unchecked Sendable {

    // Spy state
    var addedIdentifiers: [String] = []
    var removedIdentifiers: [String] = []
    var allRemoved = false
    var authorizationRequested = false
    var categoriesRegistered = false

    // Stubbable
    var stubbedAuthResult = true
    var addShouldThrow: Error?

    func add(_ request: UNNotificationRequest) async throws {
        if let error = addShouldThrow { throw error }
        addedIdentifiers.append(request.identifier)
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        removedIdentifiers.append(contentsOf: identifiers)
        addedIdentifiers.removeAll { identifiers.contains($0) }
    }

    func removeAllPendingNotificationRequests() {
        allRemoved = true
        addedIdentifiers.removeAll()
    }

    func pendingNotificationRequests() async -> [UNNotificationRequest] {
        // Return empty — tests check addedIdentifiers directly
        []
    }

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        authorizationRequested = true
        return stubbedAuthResult
    }

    func notificationSettings() async -> UNNotificationSettings {
        await UNUserNotificationCenter.current().notificationSettings()
    }

    func setNotificationCategories(_ categories: Set<UNNotificationCategory>) {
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
