import Testing
import Foundation
@testable import Parentodo

@Suite("Siri capture published list", .serialized, .tags(.integration), .todoCreatorScan)
struct SiriCapturePublishedListTests {

    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw EmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("an ambiguous-date capture publishes the created Todo into the Store list Home reads")
    @MainActor
    func capturePublishesTodoIntoStoreList() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "integ-pub")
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

        let window = try expectedNextMonthPortion()
        let plan = FuzzyTodoCapturePlan(
            title: "노재 만날까니까",
            scope: .month(year: window.year, month: window.month, portion: .mid)
        )
        _ = await FuzzyTodoCaptureFlow.run(
            "다음달 중순에 노재 만날까니까 일정 잡아줘",
            year: nil,
            isSupported: true,
            resolve: { _, _ in .success(plan) }
        )

        let published = try await waitForPublishedTodo(in: store, title: plan.title)

        #expect(published.windowStart == window.start)
        #expect(published.windowEnd == window.end)
        #expect(published.precision == .monthPortion)
        #expect(published.status == .pending)
        #expect(store.todos.filter { $0.title == plan.title }.count == 1)

        let category = TimeCategory.from(
            windowStart: published.windowStart,
            windowEnd: published.windowEnd
        )
        #expect(
            store.todosFor(category).contains { $0.id == published.id },
            "Home's category list omits the published Todo"
        )
    }

    /// Waits for the drain result, not the optimistic queue projection: the row
    /// must exist in both the authoritative snapshot and the published list.
    @MainActor
    private func waitForPublishedTodo(
        in store: FamilyDataStore,
        title: String
    ) async throws -> Todo {
        let deadline = ContinuousClock.now.advanced(by: .seconds(150))
        while ContinuousClock.now < deadline {
            if let published = store.todos.first(where: { $0.title == title && $0.status == .pending }),
               store.authoritativeTodos.contains(where: { $0.id == published.id }) {
                return published
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("no Todo titled \(title) reached the published Store list within 150s")
        throw PublishedTodoWaitError.timedOut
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

private enum PublishedTodoWaitError: Error {
    case timedOut
}

private struct EmulatorSkip: Error, CustomStringConvertible {
    var description: String { "Firebase emulator is not reachable; integration test skipped." }
}
