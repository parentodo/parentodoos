import Foundation
import Testing
@testable import Parentodo

@Suite("NewEdit edit mode", .serialized) @MainActor
struct NewEditEditModeTests {

    // MARK: - Helpers

    /// 2026-11-12 12:00 local time — a Thursday inside the week 11/8-11/14.
    private var injectedToday: Date {
        Calendar.current.date(
            from: DateComponents(year: 2026, month: 11, day: 12, hour: 12)
        )!
    }

    private func makeStore(
        mockRepo: MockTodoRepository = MockTodoRepository()
    ) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: mockRepo, familyRepo: MockFamilyRepository())
        store.familyId = "test-family"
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
            )
        ]
        return store
    }

    private func makeTodo(
        id: String = "todo-1",
        title: String = "Existing Todo",
        window: ResolvedWindow,
        subjectKind: SubjectKind = .member,
        subjectMemberId: String? = "child-1",
        memo: String? = nil
    ) -> Todo {
        Todo(
            id: id,
            guideId: nil,
            title: title,
            subjectKindOverride: subjectKind,
            subjectMemberIdOverride: subjectMemberId,
            sortOrder: 1,
            windowStart: window.windowStart,
            windowEnd: window.windowEnd,
            precision: window.precision,
            dueAt: window.dueAt,
            memo: memo,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    private var prefilledSelections: [(chip: DateChipCategory, portion: MonthPortionSelection?, date: Date?)] {
        let picked = Calendar.current.date(
            from: DateComponents(year: 2026, month: 11, day: 17, hour: 12)
        )!
        return [
            (.today, nil, nil),
            (.tomorrow, nil, nil),
            (.thisWeek, nil, nil),
            (.nextWeek, nil, nil),
            (.month(year: 2026, month: 11), .whole, nil),
            (.month(year: 2026, month: 12), .early, nil),
            (.month(year: 2027, month: 1), .mid, nil),
            (.month(year: 2026, month: 11), .late, nil),
            (.month(year: 2026, month: 11), .specificDate, picked)
        ]
    }

    // MARK: - Prefill

    @Test func editModePrefillsTitleMemoAndSubject() {
        let store = makeStore()
        let window = DateSelection.resolve(chip: .today, today: injectedToday)
        let todo = makeTodo(title: "Brush teeth", window: window, memo: "Morning and night")

        let vm = NewEditViewModel(store: store, todo: todo, today: injectedToday)

        #expect(vm.isEditing)
        #expect(vm.title == "Brush teeth")
        #expect(vm.memo == "Morning and night")
        #expect(vm.selectedSubjectKind == .member)
        #expect(vm.selectedChildIds == Set(["child-1"]))
    }

    @Test func editModePrefillsFamilySubjectWithoutMembers() {
        let store = makeStore()
        let window = DateSelection.resolve(chip: .today, today: injectedToday)
        let todo = makeTodo(
            window: window,
            subjectKind: .family,
            subjectMemberId: nil
        )

        let vm = NewEditViewModel(store: store, todo: todo, today: injectedToday)

        #expect(vm.selectedSubjectKind == .family)
        #expect(vm.selectedChildIds.isEmpty)
    }

    @Test func editModePrefillsTheDateSelectionThatReproducesTheStoredWindow() {
        for selection in prefilledSelections {
            let expected = DateSelection.resolve(
                chip: selection.chip,
                portion: selection.portion,
                selectedDate: selection.date,
                today: injectedToday
            )
            let store = makeStore()
            let todo = makeTodo(window: expected)

            let vm = NewEditViewModel(store: store, todo: todo, today: injectedToday)

            #expect(vm.selectedChip == selection.chip)
            #expect(vm.selectedPortion == selection.portion)
            #expect(vm.resolvedWindow == expected)
        }
    }

    // MARK: - Save

    @Test func editSaveUpdatesTheExistingTodoAndCreatesNothing() async {
        let repo = MockTodoRepository()
        let store = makeStore(mockRepo: repo)
        let window = DateSelection.resolve(chip: .today, today: injectedToday)
        let todo = makeTodo(title: "Before", window: window, memo: "old memo")
        store.todos = [todo]

        let vm = NewEditViewModel(store: store, todo: todo, today: injectedToday)
        #expect(vm.resolvedWindow == window)

        vm.selectChip(.tomorrow)
        #expect(vm.resolvedWindow == DateSelection.resolve(chip: .tomorrow, today: injectedToday))
        vm.selectChip(.today)

        vm.title = "  After  "
        vm.memo = "  new memo  "
        let result = await vm.validateAndSave()

        #expect(result == .success)
        #expect(repo.capturedTodoDetails?.title == "After")
        #expect(repo.capturedTodoDetails?.memo == "new memo")
        #expect(repo.capturedTodoDetails?.window?.start == window.windowStart)
        #expect(repo.capturedTodoDetails?.window?.dueAt == window.dueAt)
        #expect(repo.capturedTodoDetails?.subject != nil)
        #expect(repo.createCustomTodosCalled == false)
        #expect(store.lastError == nil)
    }

    @Test func editSaveKeepsTheStoredWindowWhenTheFormIsUnchanged() async {
        let repo = MockTodoRepository()
        let store = makeStore(mockRepo: repo)
        let window = DateSelection.resolve(chip: .thisWeek, today: injectedToday)
        let todo = makeTodo(window: window)
        store.todos = [todo]

        let vm = NewEditViewModel(store: store, todo: todo, today: injectedToday)
        let result = await vm.validateAndSave()

        #expect(result == .success)
        #expect(vm.resolvedWindow == window)
        #expect(repo.capturedTodoDetails?.window?.start == window.windowStart)
        #expect(repo.capturedTodoDetails?.window?.end == window.windowEnd)
        #expect(repo.capturedTodoDetails?.window?.dueAt == nil)
        #expect(repo.createCustomTodosCalled == false)
    }

    @Test func aMovedWeekWindowLocksTheDateAndKeepsItOnSave() async {
        let repo = MockTodoRepository()
        let store = makeStore(mockRepo: repo)
        let moved = ResolvedWindow(
            windowStart: "2031-07-08",
            windowEnd: "2031-07-14",
            precision: .week,
            dueAt: nil
        )
        let todo = makeTodo(window: moved)
        store.todos = [todo]

        let vm = NewEditViewModel(store: store, todo: todo, today: injectedToday)
        #expect(vm.scheduleLocked)

        vm.title = "Renamed"
        let result = await vm.validateAndSave()

        #expect(result == .success)
        #expect(repo.capturedTodoDetails?.window == nil)
        #expect(repo.capturedTodoDetails?.title == "Renamed")
    }

    @Test func createModeStillCreates() async {
        let repo = MockTodoRepository()
        let store = makeStore(mockRepo: repo)

        let vm = NewEditViewModel(store: store, today: injectedToday)
        #expect(vm.isEditing == false)

        vm.title = "New Todo"
        vm.selectChip(.tomorrow)
        let result = await vm.validateAndSave()

        #expect(result == .success)
        #expect(repo.createCustomTodosCalled == true)
        #expect(repo.capturedTodoDetails == nil)
    }
}
