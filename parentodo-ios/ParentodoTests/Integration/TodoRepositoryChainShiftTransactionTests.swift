import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

@Suite("TodoRepository Chain Shift Transactions", .serialized, .tags(.integration))
struct TodoRepositoryChainShiftTransactionTests {
    private struct ChainShiftRequest {
        let familyId: String
        let targetTodoId: String
        let todos: [Todo]
        let offset: DateComponents
        let actorMemberId: String
        let today: String
    }

    private struct ChainShiftExpectation {
        let baseTodos: [Todo]
        let currentTodos: [Todo]
        let targetTodoId: String
        let offset: DateComponents
        let expectedActivityTotal: Int
        let expectedShiftedDays: Int
    }

    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw EmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("each chain shift transaction appends exactly one chain-shift activity")
    @MainActor func eachChainShiftTransactionAppendsExactlyOneActivity() async throws {
        let repo = TodoRepository()
        configureGuideCreation(repo)
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId)
        let actorMemberId = "parent-actor"

        try await seedGuideTodos(repo: repo, familyId: familyId, memberId: memberId, itemCount: 3)

        let original = try await repo.fetchTodos(familyId: familyId)
        let afterFirstShift = try await performAndExpectChainShift(
            repo: repo,
            familyId: familyId,
            actorMemberId: actorMemberId,
            expectation: ChainShiftExpectation(
                baseTodos: original,
                currentTodos: original,
                targetTodoId: original[0].id,
                offset: DateComponents(day: 2),
                expectedActivityTotal: 1,
                expectedShiftedDays: 2
            )
        )

        _ = try await performAndExpectChainShift(
            repo: repo,
            familyId: familyId,
            actorMemberId: actorMemberId,
            expectation: ChainShiftExpectation(
                baseTodos: original,
                currentTodos: afterFirstShift,
                targetTodoId: afterFirstShift[0].id,
                offset: DateComponents(day: 1),
                expectedActivityTotal: 2,
                expectedShiftedDays: 3
            )
        )
    }

    @Test("chain shift transaction rolls back todo writes on injected failure")
    @MainActor func chainShiftTransactionRollsBackOnInjectedFailure() async throws {
        let repo = TodoRepository()
        configureGuideCreation(repo)
        repo.chainShiftFailureInjection = .afterTodoUpdatesBeforeActivity
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId)

        try await repo.createFromGuide(
            familyId: familyId,
            guide: makeTestGuide(itemCount: 2),
            memberId: memberId,
            anchorDate: try #require(Date.fromISODateString("2026-01-01"))
        )

        let original = try await repo.fetchTodos(familyId: familyId)
        do {
            _ = try await repo.shiftTodosWithChainTransaction(
                familyId: familyId,
                targetTodoId: original[0].id,
                affectedTodoIds: original.map(\.id),
                offset: DateComponents(day: 2),
                actorMemberId: "parent-actor",
                today: "2026-01-01"
            )
            Issue.record("Expected injected transaction failure")
        } catch {
            #expect(error.localizedDescription == "Injected chain-shift transaction failure.")
        }

        let refreshed = try await repo.fetchTodos(familyId: familyId)
        #expect(refreshed.map(\.windowStart) == original.map(\.windowStart))
        #expect(refreshed.map(\.windowEnd) == original.map(\.windowEnd))
        try await expectChainShiftActivityCount(
            familyId: familyId,
            expectedTotal: 0,
            expectedTargetTodoIds: original.map(\.id),
            actorMemberId: "parent-actor"
        )
    }

    @Test("chain shift transaction surfaces retry exhaustion distinctly")
    @MainActor func chainShiftTransactionSurfacesRetryExhaustion() async throws {
        let repo = TodoRepository()
        configureGuideCreation(repo)
        repo.chainShiftFailureInjection = .retryExhaustedBeforeCommit
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId)

        try await repo.createFromGuide(
            familyId: familyId,
            guide: makeTestGuide(itemCount: 2),
            memberId: memberId,
            anchorDate: try #require(Date.fromISODateString("2026-01-01"))
        )

        let original = try await repo.fetchTodos(familyId: familyId)
        do {
            _ = try await repo.shiftTodosWithChainTransaction(
                familyId: familyId,
                targetTodoId: original[0].id,
                affectedTodoIds: original.map(\.id),
                offset: DateComponents(day: 2),
                actorMemberId: "parent-actor",
                today: "2026-01-01"
            )
            Issue.record("Expected retry-exhausted transaction failure")
        } catch let error as TodoRepositoryTransactionError {
            switch error {
            case .retryExhausted:
                break
            default:
                Issue.record("Expected retry exhaustion, got \(error)")
            }
            #expect(error.localizedDescription == "Unable to save the chain shift because the schedule changed at the same time. Please try again.")
        } catch {
            Issue.record("Expected TodoRepositoryTransactionError.retryExhausted, got \(error)")
        }

        let refreshed = try await repo.fetchTodos(familyId: familyId)
        #expect(refreshed.map(\.windowStart) == original.map(\.windowStart))
        #expect(refreshed.map(\.windowEnd) == original.map(\.windowEnd))
        try await expectChainShiftActivityCount(
            familyId: familyId,
            expectedTotal: 0,
            expectedTargetTodoIds: original.map(\.id),
            actorMemberId: "parent-actor"
        )
    }

    @Test("chain shift transaction records conflict activity when updatedAt precondition is stale")
    @MainActor func chainShiftTransactionRecordsConflictActivityForStaleUpdatedAt() async throws {
        let repo = TodoRepository()
        configureGuideCreation(repo)
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId)
        let actorMemberId = "parent-actor"

        try await seedGuideTodos(repo: repo, familyId: familyId, memberId: memberId, itemCount: 2)
        let original = try await repo.fetchTodos(familyId: familyId)
        let expectedUpdatedAtByTodoId = Dictionary(uniqueKeysWithValues: original.compactMap { todo in
            todo.updatedAt.map { (todo.id, $0) }
        })
        #expect(expectedUpdatedAtByTodoId.count == original.count)

        try await UserRepository.firestoreDB
            .collection("family").document(familyId)
            .collection("todos").document(original[0].id)
            .updateData([
                "updated_at": Timestamp(date: Date(timeIntervalSince1970: 1_800_000_000)),
                "updated_by": "other-parent"
            ])

        do {
            _ = try await repo.shiftTodosWithChainTransaction(
                familyId: familyId,
                targetTodoId: original[0].id,
                affectedTodoIds: original.map(\.id),
                offset: DateComponents(day: 2),
                actorMemberId: actorMemberId,
                today: "2026-01-01",
                expectedUpdatedAtByTodoId: expectedUpdatedAtByTodoId
            )
            Issue.record("Expected chain-shift updated_at precondition conflict")
        } catch let error as TodoRepositoryTransactionError {
            switch error {
            case .conflictingUpdatedAt(let todoId):
                #expect(todoId == original[0].id)
            default:
                Issue.record("Expected conflictingUpdatedAt, got \(error)")
            }
            #expect(error.localizedDescription == "Unable to save the chain shift because the schedule changed at the same time. Please try again.")
        } catch {
            Issue.record("Expected TodoRepositoryTransactionError.conflictingUpdatedAt, got \(error)")
        }

        let refreshed = try await repo.fetchTodos(familyId: familyId)
        #expect(refreshed.map(\.windowStart) == original.map(\.windowStart))
        let activities = try await activitiesQuery(familyId: familyId).getDocuments()
        let conflicts = activities.documents
            .map { $0.data() }
            .filter { $0["action"] as? String == TodoActivityAction.chainShiftConflict.rawValue }
        #expect(conflicts.count == 1)
        let conflict = try #require(conflicts.first)
        #expect(conflict["created_by"] as? String == actorMemberId)
        #expect(conflict["target_todo_ids"] as? [String] == original.map(\.id).sorted())
    }
}

private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}

private extension TodoRepositoryChainShiftTransactionTests {
    @MainActor
    func seedFamily() async throws -> String {
        let familyId = "chain-shift-\(UUID().uuidString.prefix(8))"
        try await UserRepository.firestoreDB.collection("family").document(familyId).setData([
            "created_by": "test-user",
            "user_ids": ["test-user"],
            "active_parent_user_ids": ["test-user"],
            "archived_parent_user_ids": [],
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        return familyId
    }

    @MainActor
    func seedMember(familyId: String) async throws -> String {
        let ref = UserRepository.firestoreDB.collection("family").document(familyId).collection("members").document()
        try await ref.setData([
            "name": "Kid",
            "role": MemberRole.child.rawValue,
            "gender": "Boy",
            "is_born": true,
            "birth_date": Timestamp(date: Date(timeIntervalSince1970: 1_640_000_000)),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        return ref.documentID
    }

    func makeTestGuide(itemCount: Int) -> Guide {
        let items = (1...itemCount).map { index in
            GuideItem(
                id: "item-\(index)",
                title: "Test Todo \(index)",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(month: index),
                    windowDuration: .components(DateComponents(day: 7))
                ),
                sortOrder: index,
                taskType: .preEventCountdown
            )
        }
        return Guide(
            id: "chain-guide-\(UUID().uuidString.prefix(6))",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Test Guide",
            subtitle: "For transaction tests",
            icon: "checkmark",
            items: items
        )
    }

    @MainActor
    func configureGuideCreation(_ repo: TodoRepository) {
        repo.guideCreationTodayProvider = {
            Date(timeIntervalSince1970: 1_767_225_600)
        }
    }

    func shiftedWindowStarts(from todos: [Todo], days: Int) -> [String] {
        todos.map { ScheduleShiftService.addDays(days, to: $0.windowStart) }
    }

    @MainActor
    func seedGuideTodos(
        repo: TodoRepository,
        familyId: String,
        memberId: String,
        itemCount: Int
    ) async throws {
        try await repo.createFromGuide(
            familyId: familyId,
            guide: makeTestGuide(itemCount: itemCount),
            memberId: memberId,
            anchorDate: try #require(Date.fromISODateString("2026-01-01"))
        )
    }

    @MainActor
    private func performAndExpectChainShift(
        repo: TodoRepository,
        familyId: String,
        actorMemberId: String,
        expectation: ChainShiftExpectation
    ) async throws -> [Todo] {
        let changed = try await performChainShift(
            repo: repo,
            request: ChainShiftRequest(
                familyId: familyId,
                targetTodoId: expectation.targetTodoId,
                todos: expectation.currentTodos,
                offset: expectation.offset,
                actorMemberId: actorMemberId,
                today: "2026-01-01"
            )
        )
        #expect(changed.map(\.id) == expectation.currentTodos.map(\.id))

        let refreshed = try await repo.fetchTodos(familyId: familyId)
        #expect(refreshed.map(\.windowStart) == shiftedWindowStarts(
            from: expectation.baseTodos,
            days: expectation.expectedShiftedDays
        ))
        #expect(refreshed.allSatisfy { $0.updatedBy == actorMemberId })
        try await expectChainShiftActivityCount(
            familyId: familyId,
            expectedTotal: expectation.expectedActivityTotal,
            expectedTargetTodoIds: expectation.baseTodos.map(\.id),
            actorMemberId: actorMemberId
        )
        return refreshed
    }

    @MainActor
    private func performChainShift(
        repo: TodoRepository,
        request: ChainShiftRequest
    ) async throws -> [Todo] {
        try await repo.shiftTodosWithChainTransaction(
            familyId: request.familyId,
            targetTodoId: request.targetTodoId,
            affectedTodoIds: request.todos.map(\.id),
            offset: request.offset,
            actorMemberId: request.actorMemberId,
            today: request.today
        )
    }

    @MainActor
    func activitiesQuery(familyId: String) -> CollectionReference {
        UserRepository.firestoreDB
            .collection("family").document(familyId)
            .collection("activities")
    }

    @MainActor
    func expectChainShiftActivityCount(
        familyId: String,
        expectedTotal: Int,
        expectedTargetTodoIds: [String],
        actorMemberId: String
    ) async throws {
        let activities = try await activitiesQuery(familyId: familyId).getDocuments()
        let chainShiftActivities = activities.documents
            .map { $0.data() }
            .filter { $0["action"] as? String == TodoActivityAction.todoShifted.rawValue }
        #expect(chainShiftActivities.count == expectedTotal)
        guard expectedTotal > 0 else { return }
        #expect(chainShiftActivities.allSatisfy { $0["created_by"] as? String == actorMemberId })
        #expect(chainShiftActivities.allSatisfy {
            $0["target_todo_ids"] as? [String] == expectedTargetTodoIds.sorted()
        })
        #expect(chainShiftActivities.allSatisfy {
            ($0["before_snapshot"] as? [Any])?.count == expectedTargetTodoIds.count
        })
        #expect(chainShiftActivities.allSatisfy {
            ($0["after_snapshot"] as? [Any])?.count == expectedTargetTodoIds.count
        })
        let latestActivity = try #require(chainShiftActivities.last)
        let before = try #require(latestActivity["before_snapshot"] as? [[String: Any]])
        let after = try #require(latestActivity["after_snapshot"] as? [[String: Any]])
        #expect(before.compactMap { $0["todo_id"] as? String }.sorted() == expectedTargetTodoIds.sorted())
        #expect(after.compactMap { $0["todo_id"] as? String }.sorted() == expectedTargetTodoIds.sorted())
        #expect(before.map { $0["window_start"] as? String } != after.map { $0["window_start"] as? String })
        for snapshot in before {
            assertTodoActivitySnapshotComplete(snapshot)
        }
        for snapshot in after {
            assertTodoActivitySnapshotComplete(snapshot, actorMemberId: actorMemberId)
        }
        #expect(after.allSatisfy { $0["updated_by"] as? String == actorMemberId })
    }
}
