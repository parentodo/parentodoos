import Testing
import Foundation
@testable import Parentodo

// swiftlint:disable file_length

@Suite("NewEdit form rework", .serialized) @MainActor
// swiftlint:disable:next type_body_length
struct NewEditFormReworkTests {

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

    private func makeViewModel(
        store: FamilyDataStore? = nil,
        today: Date
    ) -> NewEditViewModel {
        NewEditViewModel(store: store ?? makeStore(), today: today)
    }

    /// 2026-11-12 12:00 local time — a Thursday inside the week 11/8-11/14.
    private var injectedToday: Date {
        Calendar.current.date(
            from: DateComponents(year: 2026, month: 11, day: 12, hour: 12)
        )!
    }

    // Expected-string helpers, built from locale APIs independently of the
    // view model so the test pins the chip→header mapping, not the formatter.

    private func expectedDayText(_ date: Date, weekday: Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.setLocalizedDateFormatFromTemplate("Md")
        var text = formatter.string(from: date)
        if weekday {
            let weekdayIndex = Calendar.current.component(.weekday, from: date) - 1
            text += " \(Calendar.current.shortWeekdaySymbols[weekdayIndex])"
        }
        return text
    }

    private func expectedRangeText(_ start: Date, _ end: Date) -> String {
        "\(expectedDayText(start, weekday: false)) - \(expectedDayText(end, weekday: false))"
    }

    private func expectedMonthText(year: Int, month: Int) -> String {
        let date = Calendar.current.date(from: DateComponents(year: year, month: month, day: 1))!
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.setLocalizedDateFormatFromTemplate("MMM")
        return formatter.string(from: date)
    }

    // MARK: - Date header

    @Test func headerDiffersPerChip() {
        let vm = makeViewModel(today: injectedToday)

        vm.selectChip(.today)
        #expect(vm.dateHeaderText == expectedDayText(injectedToday, weekday: true))

        vm.selectChip(.tomorrow)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: injectedToday)!
        #expect(vm.dateHeaderText == expectedDayText(tomorrow, weekday: true))

        vm.selectChip(.thisWeek)
        #expect(vm.dateHeaderText == "11/8 - 11/14")

        vm.selectChip(.nextWeek)
        #expect(vm.dateHeaderText == "11/15 - 11/21")

        vm.selectChip(.month(year: 2026, month: 11))
        #expect(vm.dateHeaderText == expectedMonthText(year: 2026, month: 11))

        vm.selectPortion(.mid)
        #expect(vm.dateHeaderText == "11/11 - 11/20")

        vm.selectPortion(.specificDate)
        let picked = Calendar.current.date(
            from: DateComponents(year: 2026, month: 11, day: 17, hour: 12)
        )!
        vm.selectSpecificDate(picked)
        #expect(vm.dateHeaderText == expectedDayText(picked, weekday: false))
    }

    @Test func headerUsesInjectedDateNotClock() {
        let earlier = makeViewModel(today: injectedToday)
        earlier.selectChip(.today)
        let later = makeViewModel(
            today: Calendar.current.date(byAdding: .day, value: 1, to: injectedToday)!
        )
        later.selectChip(.today)

        #expect(earlier.dateHeaderText != later.dateHeaderText)
        #expect(later.dateHeaderText == expectedDayText(
            Calendar.current.date(byAdding: .day, value: 1, to: injectedToday)!,
            weekday: true
        ))
    }

    // MARK: - Month chip defaults to whole

    @Test func monthChipSelectsWholePortion() {
        let vm = makeViewModel(today: injectedToday)

        vm.selectChip(.month(year: 2026, month: 11))
        #expect(vm.selectedPortion == .whole)
        #expect(vm.showPortionRow == true)

        vm.selectPortion(.mid)
        #expect(vm.selectedPortion == .mid)

        // Non-month chips still clear the portion.
        vm.selectChip(.today)
        #expect(vm.selectedPortion == nil)
    }

    // MARK: - Fresh form defaults

    @Test func freshFormDefaultsToFamilySubject() {
        let vm = makeViewModel(today: injectedToday)

        #expect(vm.selectedSubjectKind == .family)
        #expect(vm.selectedChildIds.isEmpty)
        #expect(vm.isSubjectOptionSelected(.family) == true)
    }
}
