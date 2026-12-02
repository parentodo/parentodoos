import Testing
import Foundation
@testable import Parentodo

// swiftlint:disable file_length

@Suite("NewEdit guide selection", .serialized) @MainActor
// swiftlint:disable:next type_body_length
struct NewEditSelectionTests {

    // MARK: - Helpers

    private func makeStore(
        mockRepo: MockTodoRepository = MockTodoRepository(),
        mockFamilyRepo: MockFamilyRepository = MockFamilyRepository()
    ) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: mockRepo, familyRepo: mockFamilyRepo)
        store.currentUserId = "user-1"
        store.members = [
            FamilyMemberInfo(
                id: "parent-1",
                name: "Parent",
                role: "parent",
                gender: "female",
                isBorn: true,
                birthDate: nil,
                userId: "user-1"
            ),
            FamilyMemberInfo(
                id: "child-1",
                name: "Child",
                role: MemberRole.child.rawValue,
                gender: "Boy",
                isBorn: true,
                birthDate: nil
            ),
            FamilyMemberInfo(
                id: "child-2",
                name: "Second",
                role: MemberRole.child.rawValue,
                gender: "Girl",
                isBorn: true,
                birthDate: nil
            )
        ]
        return store
    }

    private func makeGuideRecord(
        id: String = "guide-1",
        sourceGuideId: String = "kr_birth_preparation",
        memberIds: [String] = ["child-1"]
    ) -> GuideRecord {
        GuideRecord(
            id: id, sourceGuideId: sourceGuideId,
            anchorType: .birthDate,
            subscriptions: memberIds.map { memberId in
                GuideSubscription(
                    id: "\(id):\(memberId)",
                    guideId: sourceGuideId,
                    subjectMemberId: memberId,
                    anchorRef: AnchorRef(ownerMemberId: memberId, kind: .birthDate),
                    guideVersion: 1,
                    startedAt: Date(timeIntervalSince1970: 0)
                )
            }
        )
    }

    // MARK: - Guide Selection

    @Test func selectGuideAutoSelectsChildren() {
        let store = makeStore()
        let guide = makeGuideRecord(
            memberIds: ["child-1", "child-2"]
        )
        store.activeGuides = [guide]

        let vm = NewEditViewModel(store: store)
        vm.selectGuide(guide.id)

        #expect(vm.selectedGuide?.id == "guide-1")
        #expect(
            vm.selectedChildIds == Set(["child-1", "child-2"])
        )
    }
    @Test func selectNoneGuideKeepsManualSelection() {
        let store = makeStore()
        let vm = NewEditViewModel(store: store)
        vm.selectedSubjectKind = .member
        vm.selectedChildIds = Set(["child-1"])
        vm.selectGuide(nil)

        #expect(vm.selectedGuide == nil)
        #expect(vm.selectedChildIds == Set(["child-1"]))
        #expect(vm.isSubjectOptionEnabled(.family) == true)
    }

    // MARK: - Date Chip Selection
    @Test func selectMonthChipShowsPortionRow() {
        let store = makeStore()
        let vm = NewEditViewModel(store: store)

        vm.selectChip(.month(year: 2026, month: 5))
        #expect(vm.showPortionRow == true)

        vm.selectChip(.today)
        #expect(vm.showPortionRow == false)
    }
    @Test func selectChipResetsAllState() {
        let store = makeStore()
        let vm = NewEditViewModel(store: store)

        vm.selectChip(.month(year: 2026, month: 5))
        vm.selectPortion(.mid)
        vm.selectPortion(.specificDate)

        // Now switch chip — should reset everything
        vm.selectChip(.today)
        #expect(vm.selectedPortion == nil)
        #expect(vm.selectedDate == nil)
        #expect(vm.showCalendarPicker == false)
    }
    @Test func selectSpecificDateKeepsCalendarOpen() {
        let store = makeStore()
        let vm = NewEditViewModel(store: store)

        vm.selectChip(.month(year: 2026, month: 5))
        vm.selectPortion(.specificDate)
        #expect(vm.showCalendarPicker == true)

        let date = Date()
        vm.selectSpecificDate(date)
        #expect(vm.selectedDate == date)
        // Calendar stays open
        #expect(vm.showCalendarPicker == true)
    }

    // MARK: - canSave
    @Test func resolvedWindowMatchesSelectedChip() {
        let store = makeStore()
        let vm = NewEditViewModel(store: store)

        vm.selectChip(.today)
        let result = vm.resolvedWindow
        #expect(result.precision == .day)
        #expect(result.windowStart == Date().isoDateString)
    }
    @Test func resolvedWindowWithMonthPortion() {
        let store = makeStore()
        let vm = NewEditViewModel(store: store)

        vm.selectChip(.month(year: 2026, month: 5))
        vm.selectPortion(.early)
        let result = vm.resolvedWindow
        #expect(result.precision == .monthPortion)
        #expect(result.windowStart == "2026-05-01")
        #expect(result.windowEnd == "2026-05-10")
    }
}
