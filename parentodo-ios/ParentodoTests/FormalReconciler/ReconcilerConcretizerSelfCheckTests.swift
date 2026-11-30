import Foundation
import Testing
@testable import Parentodo

/// S5 self-check: the model's Desired(world, day) must be what the real schedulers, PromotionEngine,
/// SlotAllocator and the coordinator put in the OS queue, for every abstract world of 2 Todos on day 0 and
/// day 1. The day of every request comes from its trigger date, so this also checks that each request of a
/// day triggers on that day in the device zone.
@Suite("Reconciler concretizer self-check", .serialized)
@MainActor
struct ReconcilerConcretizerSelfCheckTests {
    static let worlds: [[AbstractValue]] = AbstractValue.allCases.flatMap { first in
        AbstractValue.allCases.map { [first, $0] }
    }

    @Test("every abstract world schedules exactly Desired", ProcessWideStateSerialized(),
          .timeLimit(.minutes(10)), arguments: [0, 1])
    func desiredMatchesTheCode(day: Int) async throws {
        #expect(Self.worlds.count == 9)
        let epochInstant = ReconcilerConcretizer.now(day: day).timeIntervalSince1970
        print("RECONCILER-CONCRETIZER epoch=\(ReconcilerConcretizer.civilDate(0)) day=\(day) instant=\(epochInstant)")
        for world in Self.worlds {
            RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
            RescheduleCoordinator.reconciliationTail = nil
            let center = GatedNotificationCenter(gating: false)
            let debounce = DebounceGate()
            let coordinator = RescheduleCoordinator(
                notificationCenter: center,
                clock: ReconcilerConcretizer.clock { day },
                debounceSleep: { try await debounce.wait($0) }
            )
            let session = ReconcilerConcretizer.session(2)
            coordinator.activateSession(session)
            await coordinator.loadBriefingConfig(familyId: session.familyId, repository: MockTodoRepository())
            coordinator.updateSnapshot(todos: ReconcilerConcretizer.todos(world), members: [], for: session)
            await coordinator.performReschedule()

            let live = Set(center.pendingRequests.map(ReconcilerConcretizer.project))
            let desired = ReconcilerConcretizer.desired(world, day: day, session: 2)
            #expect(live == desired, "world \(world) day \(day): OS \(live.sorted { $0.description < $1.description })")
            let claims = Set(RescheduleCoordinator.scheduledIdentifiers.map(ReconcilerConcretizer.abstractId))
            #expect(claims == Set(desired.map(\.id)), "world \(world) day \(day): claims \(claims.sorted())")
            coordinator.resetSession(signedOut: false)
        }
    }
}
