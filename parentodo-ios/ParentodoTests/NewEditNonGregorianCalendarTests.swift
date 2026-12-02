import Foundation
import Testing
@testable import Parentodo

@Suite("NewEdit on non-Gregorian device calendars", .serialized) @MainActor
struct NewEditNonGregorianCalendarTests {

    private func deviceCalendar(_ identifier: Calendar.Identifier, locale: String) -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.locale = Locale(identifier: locale)
        calendar.timeZone = .current
        return calendar
    }

    private var buddhist: Calendar { deviceCalendar(.buddhist, locale: "th_TH") }

    private var gregorian: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    private func currentGregorianMonth() throws -> (year: Int, month: Int) {
        let components = gregorian.dateComponents([.year, .month], from: Date())
        return (try #require(components.year), try #require(components.month))
    }

    private func gregorianMonthWindow(year: Int, month: Int) throws -> (start: String, end: String) {
        let start = try #require(gregorian.date(from: DateComponents(year: year, month: month, day: 1)))
        let days = try #require(gregorian.range(of: .day, in: .month, for: start)).count
        return (
            String(format: "%04d-%02d-01", year, month),
            String(format: "%04d-%02d-%02d", year, month, days)
        )
    }

    private func makeStore(mockRepo: MockTodoRepository = MockTodoRepository()) -> FamilyDataStore {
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

    private func makeTodo(windowStart: String, windowEnd: String, precision: Precision) -> Todo {
        Todo(
            id: "todo-1",
            guideId: nil,
            title: "Existing Todo",
            subjectKindOverride: .family,
            subjectMemberIdOverride: nil,
            sortOrder: 1,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    @Test func buddhistFirstMonthChipIsTheGregorianCurrentMonth() throws {
        let vm = NewEditViewModel(store: makeStore(), calendar: buddhist)
        let current = try currentGregorianMonth()

        #expect(vm.monthChips.first == .month(year: current.year, month: current.month))
    }

    @Test func buddhistWholeMonthPreviewIsTheGregorianCurrentMonth() throws {
        let vm = NewEditViewModel(store: makeStore(), calendar: buddhist)
        let current = try currentGregorianMonth()
        let expected = try gregorianMonthWindow(year: current.year, month: current.month)

        vm.selectChip(try #require(vm.monthChips.first))

        #expect(vm.resolvedWindow.windowStart == expected.start)
        #expect(vm.resolvedWindow.windowEnd == expected.end)
        #expect(vm.resolvedWindow.precision == .month)
    }

    @Test func buddhistWholeMonthSaveSendsGregorianYear() async throws {
        let mockRepo = MockTodoRepository()
        let vm = NewEditViewModel(store: makeStore(mockRepo: mockRepo), calendar: buddhist)
        let current = try currentGregorianMonth()
        let expected = try gregorianMonthWindow(year: current.year, month: current.month)
        vm.title = "Book a checkup"
        vm.selectChip(try #require(vm.monthChips.first))

        let result = await vm.validateAndSave()

        #expect(result == .success)
        let selection = try #require(mockRepo.capturedCustomTodoSelection)
        #expect(selection.kind == .month)
        #expect(selection.year == current.year)
        #expect(selection.month == current.month)
        #expect(selection.portion == .all)
        #expect(mockRepo.capturedCustomTodoWindowStart == expected.start)
        #expect(mockRepo.capturedCustomTodoWindowEnd == expected.end)
    }

    @Test func buddhistSpecificDateSaveSendsGregorianComponents() async throws {
        let mockRepo = MockTodoRepository()
        let current = try currentGregorianMonth()
        let firstDay = try #require(
            gregorian.date(from: DateComponents(year: current.year, month: current.month, day: 1, hour: 12))
        )
        let vm = NewEditViewModel(store: makeStore(mockRepo: mockRepo), today: firstDay, calendar: buddhist)
        let picked = try #require(
            gregorian.date(from: DateComponents(year: current.year, month: current.month, day: 15, hour: 12))
        )
        vm.title = "Pay the school fee"
        vm.selectChip(try #require(vm.monthChips.first))
        vm.selectPortion(.specificDate)

        #expect(vm.monthScope?.contains(vm.datePickerSeedDate) == true)
        vm.selectSpecificDate(picked)
        #expect(vm.monthScope?.contains(picked) == true)

        let result = await vm.validateAndSave()

        #expect(result == .success)
        let selection = try #require(mockRepo.capturedCustomTodoSelection)
        #expect(selection.year == current.year)
        #expect(selection.month == current.month)
        #expect(selection.day == 15)
        #expect(selection.portion == .date)
    }

    @Test func buddhistEditPrefillsAMonthChipTheSheetOffers() throws {
        let current = try currentGregorianMonth()
        let window = try gregorianMonthWindow(year: current.year, month: current.month)
        let todo = makeTodo(windowStart: window.start, windowEnd: window.end, precision: .month)

        let vm = NewEditViewModel(store: makeStore(), todo: todo, calendar: buddhist)

        #expect(vm.selectedChip == .month(year: current.year, month: current.month))
        #expect(vm.monthChips.contains(vm.selectedChip))
        #expect(vm.selectedPortion == .whole)
        #expect(vm.resolvedWindow.windowStart == window.start)
        #expect(vm.resolvedWindow.windowEnd == window.end)
    }

    @Test func japaneseWholeMonthSaveSucceeds() async throws {
        let mockRepo = MockTodoRepository()
        let vm = NewEditViewModel(
            store: makeStore(mockRepo: mockRepo),
            calendar: deviceCalendar(.japanese, locale: "ja_JP")
        )
        let current = try currentGregorianMonth()
        vm.title = "Renew the stroller insurance"
        vm.selectChip(try #require(vm.monthChips.first))

        let result = await vm.validateAndSave()

        #expect(result == .success)
        let selection = try #require(mockRepo.capturedCustomTodoSelection)
        #expect(selection.isValid)
        #expect(selection.year == current.year)
        #expect(selection.month == current.month)
    }

    @Test func islamicFirstMonthChipPreviewSpansAGregorianMonth() throws {
        let vm = NewEditViewModel(
            store: makeStore(),
            calendar: deviceCalendar(.islamicUmmAlQura, locale: "ar_SA")
        )
        let current = try currentGregorianMonth()
        let expected = try gregorianMonthWindow(year: current.year, month: current.month)

        vm.selectChip(try #require(vm.monthChips.first))

        #expect(vm.resolvedWindow.windowStart == expected.start)
        #expect(vm.resolvedWindow.windowEnd == expected.end)
    }

    @Test func islamicHeaderNamesTheGregorianMonthAndDays() throws {
        let vm = NewEditViewModel(
            store: makeStore(),
            calendar: deviceCalendar(.islamicUmmAlQura, locale: "en_US@calendar=islamic-umalqura")
        )
        var gregorianEnglish = gregorian
        gregorianEnglish.locale = Locale(identifier: "en_US")
        let month = NewEditViewModel.headerFormatter(template: "MMM", calendar: gregorianEnglish)
        let day = NewEditViewModel.headerFormatter(template: "Md", calendar: gregorianEnglish)

        vm.selectChip(try #require(vm.monthChips.first))
        let monthStart = try #require(Date.fromISODateString(vm.resolvedWindow.windowStart))
        #expect(vm.dateHeaderText == month.string(from: monthStart))

        vm.selectChip(.thisWeek)
        let weekStart = try #require(Date.fromISODateString(vm.resolvedWindow.windowStart))
        let weekEnd = try #require(Date.fromISODateString(vm.resolvedWindow.windowEnd))
        #expect(vm.dateHeaderText == "\(day.string(from: weekStart)) - \(day.string(from: weekEnd))")
    }

    @Test(arguments: [
        (Calendar.Identifier.islamicUmmAlQura, "ar_SA@calendar=islamic-umalqura"),
        (.hebrew, "he_IL@calendar=hebrew"),
        (.persian, "fa_IR@calendar=persian"),
        (.chinese, "zh_CN@calendar=chinese")
    ])
    func monthChipLabelsNameTheGregorianMonthTheHeaderShows(
        identifier: Calendar.Identifier,
        locale: String
    ) throws {
        let vm = NewEditViewModel(store: makeStore(), calendar: deviceCalendar(identifier, locale: locale))
        var named = gregorian
        named.locale = Locale(identifier: locale)

        let labels = vm.monthChips.map { $0.displayName(in: vm.calendar) }
        #expect(Set(labels).count == vm.monthChips.count, "month chip labels repeat: \(labels)")

        for chip in vm.monthChips {
            guard case .month(_, let month) = chip else { continue }
            vm.selectChip(chip)
            let short = named.shortStandaloneMonthSymbols[month - 1]
            let wide = named.standaloneMonthSymbols[month - 1]
            #expect(chip.displayName(in: vm.calendar) == short, "chip \(chip.id)")
            #expect([short, wide].contains(vm.dateHeaderText), "header for chip \(chip.id): \(vm.dateHeaderText)")
        }
    }

    @Test func saveSendsTheSheetCalendarsFirstWeekday() async throws {
        let mockRepo = MockTodoRepository()
        var device = deviceCalendar(.gregorian, locale: "en_US")
        device.firstWeekday = Calendar.current.firstWeekday == 2 ? 7 : 2
        let vm = NewEditViewModel(store: makeStore(mockRepo: mockRepo), calendar: device)
        vm.title = "Book a checkup"
        vm.selectChip(try #require(vm.monthChips.first))

        let result = await vm.validateAndSave()

        #expect(result == .success)
        #expect(mockRepo.capturedCustomTodoFirstWeekday == device.firstWeekday)
    }

    @Test func todayHeaderNamesTheWeekdayInTheSheetLocale() throws {
        let vm = NewEditViewModel(store: makeStore(), calendar: deviceCalendar(.gregorian, locale: "ko_KR"))
        var korean = gregorian
        korean.locale = Locale(identifier: "ko_KR")

        vm.selectChip(.today)
        let start = try #require(Date.fromISODateString(vm.resolvedWindow.windowStart))
        let weekday = korean.shortWeekdaySymbols[korean.component(.weekday, from: start) - 1]

        #expect(vm.dateHeaderText.hasSuffix(" \(weekday)"), "\(vm.dateHeaderText)")
    }
}
