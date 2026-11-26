import Testing
import Foundation
import FirebaseAuth
import FirebaseFirestore
@testable import Parentodo

@Suite("Siri fuzzy capture integration", .serialized, .tags(.integration), .todoCreatorScan)
struct SiriFuzzyCaptureIntegrationTests {

    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw EmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("the intent queues a month-portion custom todo through the real store")
    @MainActor
    func intentQueuesMonthPortionThroughTheRealStore() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "integ-siri")
        defer { fixture.signOut() }

        let api = TodoLifecycleAPIClientRepository(clock: .device)
        let store = FamilyDataStore(
            todoRepo: TodoRepository(lifecycleAPI: api, serverMutationAPI: api),
            familyRepo: FamilyRepository(),
            userRepo: UserRepository()
        )
        await store.loadIfNeeded(uid: fixture.uid)
        #expect(store.familyId == fixture.familyId)

        let previous = FuzzyTodoCaptureRuntime.capture
        FuzzyTodoCaptureRuntime.capture = store
        defer { FuzzyTodoCaptureRuntime.capture = previous }

        let request = "다음달 중순에 노재 만날까니까 일정 잡아줘"
        let window = try expectedNextMonthPortion()
        let plan = FuzzyTodoCapturePlan(title: "노재 만날까니까", scope: .month(year: window.year, month: window.month, portion: .mid))
        _ = await FuzzyTodoCaptureFlow.run(
            request,
            year: nil,
            isSupported: true,
            resolve: { _, _ in .success(plan) }
        )

        let operation = try #require(
            try await queuedCustomTodoOperation(familyId: fixture.familyId, uid: fixture.uid),
            "no custom todo operation reached Firestore"
        )
        guard case let .customTodoCreate(payload) = operation.payload else {
            Issue.record("expected a custom todo create payload")
            return
        }

        let expected = try expectedNextMonthPortion()
        #expect(payload.title == "노재 만날까니까")
        #expect(payload.windowStart == expected.start)
        #expect(payload.windowEnd == expected.end)
        #expect(payload.precision == .monthPortion)
        #expect(payload.selection?.kind == .month)
        #expect(payload.selection?.year == expected.year)
        #expect(payload.selection?.month == expected.month)
        #expect(payload.selection?.portion == .mid)
        #expect(payload.dueAt == nil)
        #expect(payload.firstWeekday == Calendar.current.firstWeekday)
    }

    @MainActor
    private func queuedCustomTodoOperation(
        familyId: String,
        uid: String
    ) async throws -> TodoMutationOperation? {
        let snapshot = try await UserRepository.firestoreDB
            .collection("family").document(familyId)
            .collection("operations")
            .getDocuments(source: .cache)
        for document in snapshot.documents {
            let data = document.data()
            guard data["actor_uid"] as? String == uid else { continue }
            guard let operation = TodoRepository.operationFromDocument(
                id: document.documentID,
                familyId: familyId,
                data: data
            ) else { continue }
            if case .customTodoCreate = operation.payload {
                return operation
            }
        }
        return nil
    }

    private func expectedNextMonthPortion() throws -> (
        year: Int, month: Int, start: String, end: String
    ) {
        let calendar = Calendar.current
        let nextMonth = try #require(calendar.date(byAdding: .month, value: 1, to: Date()))
        let components = calendar.dateComponents([.year, .month], from: nextMonth)
        let year = try #require(components.year)
        let month = try #require(components.month)
        return (
            year,
            month,
            String(format: "%04d-%02d-11", year, month),
            String(format: "%04d-%02d-20", year, month)
        )
    }
}

private struct EmulatorSkip: Error, CustomStringConvertible {
    var description: String { "Firebase emulator is not reachable; integration test skipped." }
}
