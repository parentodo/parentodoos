import Testing
import Foundation
@testable import Parentodo

@Suite("FamilyDataStore Shifts")
struct FamilyDataStoreShiftTests {
    private func makeTodo(
        id: String,
        guideId: String? = "g1",
        sortOrder: Int = 1,
        windowStart: String = "2026-06-01",
        windowEnd: String = "2026-06-07",
        status: TodoStatus = .pending,
        dueAt: Date? = nil,
        memberId: String? = "m1",
        subscriptionId: String? = nil,
        previousStatus: TodoStatus? = nil
    ) -> Todo {
        Todo(
            id: id, guideId: guideId,
            subscriptionId: subscriptionId,
            title: "Todo \(id)",
            subjectKindOverride: memberId == nil ? .family : .member,
            subjectMemberIdOverride: memberId,
            scheduleRule: nil, sortOrder: sortOrder,
            windowStart: windowStart, windowEnd: windowEnd,
            precision: .week, dueAt: dueAt, memo: nil,
            status: status, completedAt: nil,
            taskType: nil, createdAt: nil,
            previousStatus: previousStatus
        )
    }

    private func makeGuideRecord(
        pendingUpgradeTo: Int? = nil,
        unsubscribedAt: Date? = nil
    ) -> GuideRecord {
        GuideRecord(
            id: "guide-doc-1",
            sourceGuideId: "guide-1",
            anchorType: .birthDate,
            guideVersion: 1,
            unsubscribedAt: unsubscribedAt,
            pendingUpgradeTo: pendingUpgradeTo,
            subscriptions: [
                GuideSubscription(
                    id: "guide-doc-1:m1",
                    guideId: "guide-1",
                    subjectMemberId: "m1",
                    anchorRef: AnchorRef(ownerMemberId: "m1", kind: .birthDate),
                    guideVersion: 1,
                    startedAt: Date(timeIntervalSince1970: 1_700_000_000),
                    unsubscribedAt: unsubscribedAt,
                    pendingUpgradeTo: pendingUpgradeTo
                )
            ]
        )
    }

    private func makeMember(
        id: String = "m1",
        role: MemberRole = .child,
        archivedAt: Date? = nil,
        userId: String? = nil
    ) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: id,
            name: "Member \(id)",
            role: role.rawValue,
            gender: "Boy",
            isBorn: true,
            birthDate: Date(timeIntervalSince1970: 1_700_000_000),
            archivedAt: archivedAt,
            userId: userId
        )
    }

    @MainActor
    private func configureActor(_ store: FamilyDataStore) {
        store.currentUserId = "user-1"
        store.members = [makeMember(id: "parent-1", role: .parent, userId: "user-1")]
    }

    private func makeGuide() -> Guide {
        Guide(
            id: "guide-1",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Guide",
            subtitle: "Projection fixture",
            icon: "calendar",
            items: [
                GuideItem(
                    id: "item-1",
                    title: "Guide Todo",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(day: 1),
                        windowDuration: .components(DateComponents(day: 7))
                    ),
                    sortOrder: 1,
                    taskType: nil
                )
            ]
        )
    }

    private func makeGuideOperation(
        id: String = "operation-guide-1",
        state: TodoMutationState = .queued,
        errorCode: TodoMutationErrorCode? = nil
    ) -> TodoMutationOperation {
        let anchorDate = Date(timeIntervalSince1970: 1_704_067_200)
        let subscriptionID = "guide-1__m1"
        let todo = TodoGuideTodoCreate(
            id: "\(subscriptionID)__item-1",
            title: "Guide Todo",
            guideId: "guide-1",
            sourceGuideId: "guide-1",
            sourceGuideItemId: "item-1",
            subscriptionId: subscriptionID,
            guideVersion: 1,
            subjectMemberId: "m1",
            anchorRef: AnchorRef(ownerMemberId: "m1", kind: .birthDate),
            scheduleRule: makeGuide().items[0].scheduleRule,
            sortOrder: 1,
            windowStart: "2026-06-01",
            windowEnd: "2026-06-07",
            precision: .week,
            taskType: nil
        )
        let payload = TodoGuideCreatePayload(
            guideId: "guide-1",
            guideVersion: 1,
            subjectMemberId: "m1",
            anchorDate: anchorDate,
            anchorKind: .birthDate,
            subscriptionId: subscriptionID,
            activityId: "\(subscriptionID)__subscribed",
            todoCreates: [todo]
        )
        let operation = TodoMutationOperation.guideCreate(
            id: id,
            familyId: "test-fam",
            actorUID: "user-1",
            actorMemberId: "parent-1",
            payload: payload,
            createdAt: anchorDate
        )
        return operation.withServerState(
            state: state,
            attemptCount: state == .queued ? 0 : 1,
            lastErrorCode: errorCode,
            updatedAt: anchorDate.addingTimeInterval(1)
        )
    }

    // MARK: - Firestore operation acceptance

    // MARK: - Operation failure projection and messaging

    // MARK: - toggleTodo

    // MARK: - softDeleteTodo

    // MARK: - FamilyMemberInfo computed properties

    // MARK: - Recompute edge cases

    // MARK: - memberStats edge cases

    // MARK: - Lifecycle actions

}
