import Foundation
import Testing
@testable import Parentodo

@Suite("FamilyDataStore anchor-owner filtering")
struct FamilyDataStoreAnchorOwnerTests {
    @Test("home member filters match canonical anchor owners")
    @MainActor func homeFiltersMatchAnchorOwner() {
        let store = FamilyDataStore()
        let subjectMismatch = makeTodo(
            id: "subject-mismatch", subjectMemberId: "child-2",
            anchor: AnchorRef(ownerMemberId: "child-1", kind: .birthDate)
        )
        let otherOwner = makeTodo(
            id: "other-owner", subjectMemberId: "child-2",
            anchor: AnchorRef(ownerMemberId: "child-2", kind: .birthDate)
        )
        let unanchored = makeTodo(id: "unanchored", subjectMemberId: "child-1", anchor: nil)

        store.setHomeFilters(memberIds: ["child-1"], guideIds: [], includesUnguided: true)
        let filtered = store.applyHomeFilters(to: [subjectMismatch, otherOwner, unanchored])

        #expect(filtered.map(\.id) == ["subject-mismatch", "unanchored"])
    }

    private func makeTodo(
        id: String,
        subjectMemberId: String,
        anchor: AnchorRef?
    ) -> Todo {
        Todo(
            id: id, guideId: nil, title: id, subjectKindOverride: .member,
            subjectMemberIdOverride: subjectMemberId, anchorRef: anchor,
            scheduleRule: nil, sortOrder: 1,
            windowStart: "2026-05-01", windowEnd: "2026-05-01", precision: .day,
            dueAt: nil, memo: nil, status: .pending,
            completedAt: nil, taskType: nil, createdAt: nil
        )
    }
}
