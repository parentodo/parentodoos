import Foundation
import Testing
@testable import Parentodo

/// SR-074 (Q-01): the Todo form refuses a new or changed Custom Todo window that ends before today.
@Suite("NewEdit past window", .serialized) @MainActor
struct NewEditPastWindowTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        /// The host zone, because the edit prefill parses the stored day in the process time zone.
        calendar.timeZone = .current
        return calendar
    }()

    /// 2026-11-20 12:00, so 11/1-11/10 (Early) has ended and 11/11-11/20 (Mid) ends today.
    private var injectedToday: Date { day(20) }

    private func day(_ value: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: value, hour: 12))!
    }

    private func makeStore(_ repo: MockTodoRepository) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: repo, familyRepo: MockFamilyRepository())
        store.familyId = "test-family"
        store.currentUserId = "user-1"
        let now = injectedToday
        store.clock = { now }
        store.members = [
            FamilyMemberInfo(
                id: "parent-1", name: "Parent", role: "parent", gender: "female",
                isBorn: true, birthDate: nil, userId: "user-1"
            )
        ]
        return store
    }

    private func makeTodo(window: ResolvedWindow) -> Todo {
        Todo(
            id: "todo-1", guideId: nil, title: "Existing Todo",
            subjectKindOverride: .family, subjectMemberIdOverride: nil, sortOrder: 1,
            windowStart: window.windowStart, windowEnd: window.windowEnd,
            precision: window.precision, dueAt: window.dueAt, memo: nil,
            status: .pending, completedAt: nil, taskType: nil, createdAt: nil
        )
    }

    private func createForm(
        portion: MonthPortionSelection,
        date: Date? = nil
    ) -> (NewEditViewModel, MockTodoRepository) {
        let repo = MockTodoRepository()
        let vm = NewEditViewModel(store: makeStore(repo), today: injectedToday, calendar: calendar)
        vm.title = "New Todo"
        vm.selectChip(.month(year: 2026, month: 11))
        vm.selectPortion(portion)
        if let date { vm.selectSpecificDate(date) }
        return (vm, repo)
    }

    @Test func createRefusesAMonthPortionThatEndedBeforeToday() async {
        let (vm, repo) = createForm(portion: .early)
        let result = await vm.validateAndSave()

        #expect(result == .saveFailed)
        #expect(vm.saveError == ErrorText.customTodoCreateScheduleInPast)
        #expect(repo.createCustomTodosCalled == false)
    }

    @Test func createRefusesAPastDayOfThisMonth() async {
        let (vm, repo) = createForm(portion: .specificDate, date: day(19))
        let result = await vm.validateAndSave()

        #expect(result == .saveFailed)
        #expect(vm.saveError == ErrorText.customTodoCreateScheduleInPast)
        #expect(repo.createCustomTodosCalled == false)
    }

    @Test func createKeepsAWindowThatEndsToday() async {
        let (portionForm, portionRepo) = createForm(portion: .mid)
        let portionResult = await portionForm.validateAndSave()
        let (dayForm, dayRepo) = createForm(portion: .specificDate, date: day(20))
        let dayResult = await dayForm.validateAndSave()

        #expect(portionResult == .success)
        #expect(portionRepo.createCustomTodosCalled)
        #expect(dayResult == .success)
        #expect(dayRepo.createCustomTodosCalled)
    }

    @Test func editRefusesMovingTheWindowBeforeToday() async {
        let repo = MockTodoRepository()
        let store = makeStore(repo)
        let todo = makeTodo(window: DateSelection.resolve(chip: .nextWeek, calendar: calendar, today: injectedToday))
        store.todos = [todo]
        let vm = NewEditViewModel(store: store, todo: todo, today: injectedToday, calendar: calendar)

        vm.selectChip(.month(year: 2026, month: 11))
        vm.selectPortion(.early)
        let result = await vm.validateAndSave()

        #expect(result == .saveFailed)
        #expect(vm.saveError == ErrorText.lifecycleScheduleInPast)
        #expect(repo.capturedTodoDetails == nil)
        #expect(store.todos.first == todo)
    }

    @Test func editOfAnOverdueTodoStillSavesItsTitle() async {
        let repo = MockTodoRepository()
        let store = makeStore(repo)
        let ended = DateSelection.resolve(
            chip: .month(year: 2026, month: 11),
            portion: .early,
            calendar: calendar,
            today: injectedToday
        )
        let todo = makeTodo(window: ended)
        store.todos = [todo]
        let vm = NewEditViewModel(store: store, todo: todo, today: injectedToday, calendar: calendar)

        vm.title = "Renamed"
        let result = await vm.validateAndSave()

        #expect(result == .success)
        #expect(repo.capturedTodoDetails?.title == "Renamed")
        #expect(repo.capturedTodoDetails?.window?.end == ended.windowEnd)
    }

    @Test func editLeftOpenPastMidnightChecksTheNewDay() async {
        let repo = MockTodoRepository()
        let store = makeStore(repo)
        let todo = makeTodo(window: DateSelection.resolve(chip: .nextWeek, calendar: calendar, today: injectedToday))
        store.todos = [todo]
        let vm = NewEditViewModel(store: store, todo: todo, today: day(19), calendar: calendar)

        vm.selectChip(.month(year: 2026, month: 11))
        vm.selectPortion(.specificDate)
        vm.selectSpecificDate(day(19))
        let result = await vm.validateAndSave()

        #expect(result == .saveFailed)
        #expect(vm.saveError == ErrorText.lifecycleScheduleInPast)
        #expect(vm.datePickerRange?.lowerBound == calendar.startOfDay(for: injectedToday))
        #expect(repo.capturedTodoDetails == nil)
    }

    @Test func editShowsTheRepositoryRefusalAndRestoresTheTodo() async {
        let repo = MockTodoRepository()
        repo.updateTodoDetailsHandler = { throw TodoLifecycleAPIError.scheduleInPast }
        let store = makeStore(repo)
        let todo = makeTodo(window: DateSelection.resolve(chip: .nextWeek, calendar: calendar, today: injectedToday))
        store.todos = [todo]
        let vm = NewEditViewModel(store: store, todo: todo, today: injectedToday, calendar: calendar)

        vm.selectChip(.tomorrow)
        let result = await vm.validateAndSave()

        #expect(result == .saveFailed)
        #expect(vm.saveError == ErrorText.lifecycleScheduleInPast)
        #expect(store.todos.first == todo)
    }

    @Test func thisMonthOffersOnlyPortionsThatEndTodayOrLater() {
        let vm = NewEditViewModel(store: makeStore(MockTodoRepository()), today: injectedToday, calendar: calendar)
        vm.selectChip(.month(year: 2026, month: 11))

        #expect(vm.isPortionSelectable(.early) == false)
        #expect(vm.isPortionSelectable(.mid))
        #expect(vm.isPortionSelectable(.late))
        #expect(vm.isPortionSelectable(.whole))
        #expect(vm.isPortionSelectable(.specificDate))
        #expect(vm.datePickerRange?.lowerBound == calendar.startOfDay(for: injectedToday))

        vm.selectChip(.month(year: 2026, month: 12))
        #expect(vm.isPortionSelectable(.early))
        #expect(vm.datePickerRange?.lowerBound == calendar.date(from: DateComponents(year: 2026, month: 12, day: 1)))
    }

    @Test func createSendsTheSameTodayTheFormChecked() async {
        let repo = MockTodoRepository()
        let vm = NewEditViewModel(store: makeStore(repo), today: injectedToday, calendar: calendar)
        vm.title = "New Todo"
        vm.selectChip(.today)

        _ = await vm.validateAndSave()

        #expect(vm.todayCivil == "2026-11-20")
        #expect(repo.createCustomTodosCalled)
        #expect(repo.capturedCustomTodoToday == "2026-11-20")
    }

    @Test func editMayMoveTheWindowToEndToday() async {
        let repo = MockTodoRepository()
        let store = makeStore(repo)
        let todo = makeTodo(window: DateSelection.resolve(chip: .nextWeek, calendar: calendar, today: injectedToday))
        store.todos = [todo]
        let vm = NewEditViewModel(store: store, todo: todo, today: injectedToday, calendar: calendar)

        vm.selectChip(.today)
        let result = await vm.validateAndSave()

        #expect(result == .success)
        #expect(repo.capturedTodoDetails?.window?.end == "2026-11-20")
    }
}
