import Testing
import Foundation
import FirebaseAuth
import FirebaseFirestore
@testable import Parentodo

@Suite("Siri capture server write", .serialized, .tags(.integration), .todoCreatorScan)
struct SiriCaptureServerWriteTests {

    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw EmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("the drain gets a server receipt and the todo document keeps the month portion")
    @MainActor
    func drainProducesReceiptAndTodoDocument() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "integ-srv")
        defer { fixture.signOut() }

        let api = TodoLifecycleAPIClientRepository(clock: .device)
        let repository = TodoRepository(lifecycleAPI: api, serverMutationAPI: api)
        let store = FamilyDataStore(
            todoRepo: repository,
            familyRepo: FamilyRepository(),
            userRepo: UserRepository()
        )
        await store.loadIfNeeded(uid: fixture.uid)
        #expect(store.familyId == fixture.familyId)

        let family = UserRepository.firestoreDB.collection("family").document(fixture.familyId)
        let settle = OperationSettlement(family: family)
        settle.start()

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

        let settled = try await settle.awaitSettled()
        #expect(settled.state == TodoMutationState.acknowledged.rawValue)
        #expect(settled.error == nil, "the drain reported \(settled.error ?? "nil")")

        let expected = try expectedNextMonthPortion()

        let receipts = try await family.collection("customTodoReceipts").getDocuments()
        let receipt = try #require(
            receipts.documents.first { $0.data()["window_start"] as? String == expected.start },
            "no server receipt carries the next-month window: \(receipts.documents.count) receipts"
        )
        #expect(receipt.data()["window_end"] as? String == expected.end)
        #expect(receipt.data()["precision"] as? String == Precision.monthPortion.rawValue)

        let todos = try await family.collection("todos").getDocuments()
        let todo = try #require(
            todos.documents.first { $0.data()["title"] as? String == "노재 만날까니까" },
            "no todo document was written: \(todos.documents.count) todos"
        )
        #expect(todo.data()["window_start"] as? String == expected.start)
        #expect(todo.data()["window_end"] as? String == expected.end)
        #expect(todo.data()["precision"] as? String == Precision.monthPortion.rawValue)
        #expect(todo.data()["subject_kind"] as? String == SubjectKind.family.rawValue)
    }

    private func expectedNextMonthPortion() throws -> (year: Int, month: Int, start: String, end: String) {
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

@MainActor
private final class OperationSettlement {
    struct Settled {
        let state: String
        let error: String?
    }

    private let family: DocumentReference
    private var handle: ListenerRegistration?
    private var continuation: AsyncStream<Settled>.Continuation?
    private var stream: AsyncStream<Settled>?

    init(family: DocumentReference) {
        self.family = family
    }

    func start() {
        let stream = AsyncStream<Settled> { continuation in
            self.continuation = continuation
            self.handle = family.collection("operations").addSnapshotListener { snapshot, _ in
                guard let documents = snapshot?.documents else { return }
                for document in documents {
                    let data = document.data()
                    guard data["type"] as? String == TodoMutationKind.customTodoCreate.rawValue,
                          let state = data["state"] as? String,
                          state == TodoMutationState.acknowledged.rawValue
                            || state == TodoMutationState.rejected.rawValue else { continue }
                    continuation.yield(
                        Settled(state: state, error: data["last_error_code"] as? String)
                    )
                }
            }
        }
        self.stream = stream
    }

    func awaitSettled() async throws -> Settled {
        guard let stream else { throw SettlementError.neverStarted }
        defer { handle?.remove() }
        return try await withThrowingTaskGroup(of: Settled.self) { group in
            group.addTask {
                for await settled in stream { return settled }
                throw SettlementError.streamFinished
            }
            group.addTask {
                try await Task.sleep(nanoseconds: 40_000_000_000)
                throw SettlementError.timedOut
            }
            let settled = try await group.next()!
            group.cancelAll()
            return settled
        }
    }
}

private enum SettlementError: Error {
    case neverStarted
    case streamFinished
    case timedOut
}

private struct EmulatorSkip: Error, CustomStringConvertible {
    var description: String { "Firebase emulator is not reachable; integration test skipped." }
}
