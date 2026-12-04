import Foundation
import Testing
@testable import Parentodo

@Suite("DeviceDataEraser")
@MainActor
struct DeviceDataEraserTests {
    private struct StepFailure: Error {}

    private final class Log {
        var entries: [String] = []
    }

    private func step(
        _ name: String,
        required: Bool = false,
        log: Log,
        failing: Bool = false
    ) -> DeviceDataEraser.Step {
        DeviceDataEraser.Step(name: name, isRequired: required) { _, _ in
            log.entries.append(name)
            if failing { throw StepFailure() }
        }
    }

    private let store = FamilyDataStore(todoRepo: MockTodoRepository())

    @Test("every step runs once, in the order given")
    func runsStepsInOrder() async throws {
        let log = Log()
        let eraser = DeviceDataEraser(steps: ["auth", "firestore", "notifications"].map { step($0, log: log) })

        try await eraser.erase(reason: .userRequested, store: store)

        #expect(log.entries == ["auth", "firestore", "notifications"])
    }

    @Test("a failed required step stops the erase and reports the failure")
    func requiredFailureStops() async {
        let log = Log()
        let eraser = DeviceDataEraser(steps: [
            step("auth", required: true, log: log, failing: true),
            step("firestore", log: log)
        ])

        await #expect(throws: StepFailure.self) {
            try await eraser.erase(reason: .userRequested, store: store)
        }
        #expect(log.entries == ["auth"])
    }

    @Test("a failed optional step does not stop the steps after it")
    func optionalFailureContinues() async throws {
        let log = Log()
        let eraser = DeviceDataEraser(steps: [
            step("firestore", log: log, failing: true),
            step("notifications", log: log)
        ])

        try await eraser.erase(reason: .userRequested, store: store)

        #expect(log.entries == ["firestore", "notifications"])
    }

    @Test("an erase that starts while one is running returns at once")
    func reentrantEraseReturnsAtOnce() async throws {
        let log = Log()
        let store = store
        var eraser: DeviceDataEraser?
        let reentering = DeviceDataEraser.Step(name: "auth", isRequired: true) { reason, store in
            log.entries.append("auth")
            try await eraser?.erase(reason: reason, store: store)
        }
        let built = DeviceDataEraser(steps: [reentering, step("firestore", log: log)])
        eraser = built

        try await built.erase(reason: .userRequested, store: store)

        #expect(log.entries == ["auth", "firestore"])
    }

    @Test("the reason reaches every step")
    func reasonReachesSteps() async throws {
        var seen: [SignOutReason] = []
        let eraser = DeviceDataEraser(steps: [
            DeviceDataEraser.Step(name: "auth", isRequired: true) { reason, _ in seen.append(reason) }
        ])

        let reason = SignOutReason.accountDeleted(AccountDeletionNotice(state: .deleted))
        try await eraser.erase(reason: reason, store: store)

        #expect(seen == [reason])
    }

    @Test("fu A1: the live firestore step fails when the factory leaves a cache, so the erase reports it")
    func firestoreStepReportsALeftCache() async throws {
        let eraser = DeviceDataEraser(steps: [DeviceDataEraser.firestoreStep(clearAll: { false })])

        #expect(try await eraser.erase(reason: .userRequested, store: store) == false)
    }

    @Test("fu A1: the live firestore step succeeds when every cache was cleared")
    func firestoreStepPassesAClearedCache() async throws {
        let eraser = DeviceDataEraser(steps: [DeviceDataEraser.firestoreStep(clearAll: { true })])

        #expect(try await eraser.erase(reason: .userRequested, store: store) == true)
    }

    @Test("owner 2026-11-27: a refused stored session at launch clears the pending and the delivered notifications",
          ProcessWideStateSerialized(), .timeLimit(.minutes(10)), arguments: [SignOutReason.accountGone, .sessionInvalid])
    func refusedLaunchSessionClearsQueueAndTray(reason: SignOutReason) async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        RescheduleCoordinator.reconciliationTail = nil
        let center = PermissionStatusDouble()
        center.addedIdentifiers = ["left-by-the-last-user"]
        let coordinator = RescheduleCoordinator(notificationCenter: center)
        let eraser = DeviceDataEraser(steps: [DeviceDataEraser.listenersStep(rescheduleCoordinator: coordinator)])

        try await eraser.erase(reason: reason, store: store)

        #expect(center.addedIdentifiers.isEmpty)
        #expect(center.deliveredClears == 1)
    }
}
