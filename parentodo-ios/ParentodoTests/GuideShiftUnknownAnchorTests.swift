import Foundation
import Testing
@testable import Parentodo

/// ADR 0002 ships without the data backfill, so a school-entry subscription has no stored anchor and a Member may
/// have no birth_civil_date yet. A shift of such a Guide Todo behaves as it did before: it moves the stored window by
/// the requested amount.
@Suite("Guide shift with an anchor that is not known yet")
@MainActor
struct GuideShiftUnknownAnchorTests {
    nonisolated static let kinds: [AnchorKind] = [.schoolEntryDate, .birthDate]

    @Test("a chain shift is sent to the repository", arguments: kinds)
    func chainShift(kind: AnchorKind) async throws {
        let (store, repo) = Self.makeStore(kind: kind)

        await store.applyShiftWithChain(todoId: "t1", offset: DateComponents(month: 1))

        #expect(store.lastError == nil)
        #expect(repo.chainShiftTransactionCalled)
        #expect(repo.capturedChainShiftAffectedTodoIds == ["t1"])
        #expect(repo.capturedChainShiftMode == .chain)
    }

    @Test("a solo shift is sent to the repository", arguments: kinds)
    func soloShift(kind: AnchorKind) async throws {
        let (store, repo) = Self.makeStore(kind: kind)

        await store.applyShiftSolo(todoId: "t1", offset: DateComponents(month: 1))

        #expect(store.lastError == nil)
        #expect(repo.chainShiftTransactionCalled)
        #expect(repo.capturedChainShiftAffectedTodoIds == ["t1"])
    }

    @Test("a backfill conflict subscription is still refused", arguments: kinds)
    func conflictRefused(kind: AnchorKind) async throws {
        let (store, repo) = Self.makeStore(kind: kind)
        store.activeGuides = [
            GuideRecord(
                id: "guide-1", sourceGuideId: "guide-1", anchorType: .schoolEntryDate, guideVersion: 1,
                subscriptions: [
                    GuideSubscription(
                        id: "guide-1__child-1", guideId: "guide-1", subjectMemberId: "child-1",
                        anchorRef: AnchorRef(ownerMemberId: "child-1", kind: kind), guideVersion: 1,
                        startedAt: Date(timeIntervalSince1970: 1_700_000_000), anchorBackfill: .conflict
                    )
                ]
            )
        ]

        await store.applyShiftWithChain(todoId: "t1", offset: DateComponents(month: 1))

        #expect(store.lastError != nil)
        #expect(repo.chainShiftTransactionCalled == false)
        #expect(store.todos.map(\.windowStart) == ["2025-03-01"])
    }

    static func makeStore(kind: AnchorKind) -> (FamilyDataStore, MockTodoRepository) {
        let repo = MockTodoRepository()
        let stored = makeTodo(kind: kind, windowStart: "2025-03-01", windowEnd: "2025-03-14")
        repo.chainShiftTransactionResult = [makeTodo(kind: kind, windowStart: "2025-04-01", windowEnd: "2025-04-14")]
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "fam-1"
        store.currentUserId = "user-1"
        store.members = [
            FamilyMemberInfo(
                id: "parent-1", name: "Parent", role: MemberRole.parent.rawValue, gender: "female",
                isBorn: true, birthDate: nil, userId: "user-1"
            ),
            FamilyMemberInfo(
                id: "child-1", name: "Child", role: MemberRole.child.rawValue, gender: "Boy",
                isBorn: true, birthDate: Date(timeIntervalSince1970: 1_514_808_000)
            )
        ]
        store.todos = [stored]
        return (store, repo)
    }

    static func makeTodo(kind: AnchorKind, windowStart: String, windowEnd: String) -> Todo {
        Todo(
            id: "t1",
            guideId: "guide-1",
            subscriptionId: "guide-1__child-1",
            title: "t1",
            subjectKindOverride: .member,
            subjectMemberIdOverride: "child-1",
            anchorRef: AnchorRef(ownerMemberId: "child-1", kind: kind),
            anchorOffset: nil,
            scheduleRule: ScheduleRule(
                distance: DateComponents(year: 7),
                windowDuration: .components(DateComponents(day: 14))
            ),
            shiftIntent: .unchanged,
            sortOrder: 1,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .period,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }
}
