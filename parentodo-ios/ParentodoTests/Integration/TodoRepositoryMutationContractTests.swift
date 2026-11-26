import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("Firestore operation acceptance", .serialized, .tags(.integration), .todoCreatorScan)
struct TodoRepositoryMutationContractTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw TodoOperationEmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("REQ-004 REQ-005 operation listener observes a persisted queued Guide operation")
    @MainActor
    func req004Req005OperationListenerObservesPersistedQueuedGuideOperation() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(
            prefix: "operation-listener",
            includeChild: true
        )
        defer { fixture.signOut() }

        let repository = TodoRepository()
        // SR-029: the 2024 Guide items must still be open on the send day.
        repository.operationDrainClock = { Date(timeIntervalSince1970: 1_704_067_200) }
        #expect(repository.beginOperationDrain(familyId: fixture.familyId))
        let probe = OperationListenerProbe()
        guard let listener = repository.listenToOperations(
            familyId: fixture.familyId,
            onChange: { operations in
                Task { await probe.record(operations) }
            }
        ) else {
            Issue.record("Expected operation listener")
            return
        }
        defer { listener.cancel() }

        let guide = makeGuide(id: "guide-listener-\(uniqueSuffix())")
        let memberID = try #require(fixture.childMemberIds.first)
        let projection = try await repository.queueGuideCreate(
            familyId: fixture.familyId,
            guide: guide,
            memberId: memberID,
            anchorDate: Date(timeIntervalSince1970: 1_704_067_200),
            actorMemberId: fixture.parentMemberId
        )

        let observed = try await waitForOperation(
            id: projection.operation.id,
            state: .queued,
            probe: probe
        )
        try await waitForPendingWrites(UserRepository.firestoreDB)
        let loaded = try await repository.loadOperations(familyId: fixture.familyId)
        let operationData = try #require(
            try await UserRepository.firestoreDB
                .collection("family")
                .document(fixture.familyId)
                .collection("operations")
                .document(projection.operation.id)
                .getDocument(source: .server)
                .data()
        )

        #expect(observed.id == projection.operation.id)
        #expect(observed.state == .queued)
        #expect(loaded.contains { $0.id == projection.operation.id && $0.state == .queued })
        #expect(operationData["state"] as? String == TodoMutationState.queued.rawValue)
        #expect(projection.todos.count == guide.items.count)
        repository.operationDrainFamilies.remove(fixture.familyId)
        await repository.drainOperations(familyId: fixture.familyId)
    }

    @Test("REQ-007 concurrent Guide drains preserve missing documents and one generation")
    @MainActor
    func req007ConcurrentGuideDrainsPreserveMissingDocumentsAndOneGeneration() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(
            prefix: "operation-guide-drain",
            includeChild: true
        )
        defer { fixture.signOut() }

        let database = UserRepository.firestoreDB
        let family = database.collection("family").document(fixture.familyId)
        let repository = TodoRepository()
        #expect(repository.beginOperationDrain(familyId: fixture.familyId))
        let guide = makeGuide(id: "guide-drain-\(uniqueSuffix())")
        let memberID = try #require(fixture.childMemberIds.first)
        let anchorDate = Date(timeIntervalSince1970: 1_704_067_200)

        let first = try await repository.queueGuideCreate(
            familyId: fixture.familyId,
            guide: guide,
            memberId: memberID,
            anchorDate: anchorDate,
            actorMemberId: fixture.parentMemberId
        )
        let second = try await repository.queueGuideCreate(
            familyId: fixture.familyId,
            guide: guide,
            memberId: memberID,
            anchorDate: anchorDate,
            actorMemberId: fixture.parentMemberId
        )
        try await waitForPendingWrites(database)

        let todoDocumentsBeforeDrain = try await family.collection("todos").getDocuments(source: .server)
        #expect(todoDocumentsBeforeDrain.documents.isEmpty)
        #expect(first.subscriptionId == second.subscriptionId)
        #expect(first.todos.map(\.id) == second.todos.map(\.id))

        repository.operationDrainFamilies = []
        let firstDrainer = TodoRepository()
        let secondDrainer = TodoRepository()
        // SR-029: the 2024 Guide items must still be open on the send day.
        firstDrainer.operationDrainClock = { anchorDate }
        secondDrainer.operationDrainClock = { anchorDate }
        async let firstDrain: Void = firstDrainer.drainOperations(familyId: fixture.familyId)
        async let secondDrain: Void = secondDrainer.drainOperations(familyId: fixture.familyId)
        _ = await (firstDrain, secondDrain)
        try await waitForPendingWrites(database)

        let subscriptions = try await family.collection("guideSubscriptions").getDocuments(source: .server)
        let todos = try await family.collection("todos").getDocuments(source: .server)
        let operations = try await family.collection("operations").getDocuments(source: .server)

        #expect(subscriptions.documents.count == 1)
        #expect(todos.documents.count == guide.items.count)
        // D-22 stopped writing activity documents and Rules no longer cover the collection,
        // so only the admin path can still confirm that a drain writes none.
        #expect(try await ProjectionFixtureSupport(familyId: fixture.familyId).documentIDs("activities").isEmpty)
        let operationStates = Dictionary(uniqueKeysWithValues: operations.documents.map {
            ($0.documentID, $0.data()["state"] as? String)
        })
        #expect(operationStates[first.operation.id] == TodoMutationState.acknowledged.rawValue)
        #expect(operationStates[second.operation.id] == TodoMutationState.acknowledged.rawValue)
    }

    private func makeGuide(id: String) -> Guide {
        Guide(
            id: id,
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Firestore operation guide",
            subtitle: "Acceptance fixture",
            icon: "calendar",
            items: [
                GuideItem(
                    id: "item-1",
                    title: "First milestone",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(day: 1),
                        windowDuration: .components(DateComponents(day: 7))
                    ),
                    sortOrder: 1,
                    taskType: nil
                ),
                GuideItem(
                    id: "item-2",
                    title: "Second milestone",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(day: 14),
                        windowDuration: .components(DateComponents(day: 7))
                    ),
                    sortOrder: 2,
                    taskType: nil
                )
            ]
        )
    }

    private func uniqueSuffix() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
    }
}

private actor OperationListenerProbe {
    private var snapshots: [[TodoMutationOperation]] = []

    func record(_ operations: [TodoMutationOperation]) {
        snapshots.append(operations)
    }

    func operation(id: String, state: TodoMutationState) -> TodoMutationOperation? {
        snapshots.reversed().compactMap { operations in
            operations.first { $0.id == id && $0.state == state }
        }.first
    }
}

private func waitForOperation(
    id: String,
    state: TodoMutationState,
    probe: OperationListenerProbe
) async throws -> TodoMutationOperation {
    for _ in 0..<3000 {
        if let operation = await probe.operation(id: id, state: state) {
            return operation
        }
        try await Task.sleep(nanoseconds: 20_000_000)
    }
    throw TodoOperationContractError.operationWasNotObserved(id)
}

@MainActor
private func waitForPendingWrites(_ database: Firestore) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        database.waitForPendingWrites { error in
            if let error {
                continuation.resume(throwing: error)
            } else {
                continuation.resume()
            }
        }
    }
}

private enum TodoOperationContractError: Error {
    case operationWasNotObserved(String)
}

private struct TodoOperationEmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping Firestore operation acceptance tests"
}
