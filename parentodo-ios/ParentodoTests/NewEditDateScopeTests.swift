import Foundation
import Testing
@testable import Parentodo

@Suite("NewEdit date scope", .serialized) @MainActor
struct NewEditDateScopeTests {

    // MARK: - Helpers

    private func makeViewModel() -> NewEditViewModel {
        let store = FamilyDataStore(
            todoRepo: MockTodoRepository(),
            familyRepo: MockFamilyRepository()
        )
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
        return NewEditViewModel(store: store)
    }

    private func makeDate(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
        try #require(
            Calendar.current.date(from: DateComponents(year: year, month: month, day: day))
        )
    }

    // MARK: - Month Scope

    @Test func monthScopeCoversOnlyTheChipMonth() throws {
        let vm = makeViewModel()
        vm.selectChip(.month(year: 2024, month: 2))

        let scope = try #require(vm.monthScope)

        #expect(scope.contains(try makeDate(2024, 2, 1)))
        #expect(scope.contains(try makeDate(2024, 2, 29)))
        #expect(scope.contains(try makeDate(2024, 1, 31)) == false)
        #expect(scope.contains(try makeDate(2024, 3, 1)) == false)

        vm.selectChip(.today)
        #expect(vm.monthScope == nil)
    }

    // MARK: - Picker Seeding

    @Test func openingCalendarShowsSeedInsideChipMonth() throws {
        let vm = makeViewModel()
        let now = Date()
        let components = Calendar.current.dateComponents([.year, .month], from: now)
        let currentYear = try #require(components.year)
        let currentMonth = try #require(components.month)
        vm.selectChip(.month(year: currentYear, month: currentMonth))

        vm.selectPortion(.specificDate)

        #expect(vm.selectedDate == nil)
        #expect(vm.isSpecificDateSelectionIncomplete)
        #expect(vm.datePickerSelection == vm.datePickerSeedDate)
        #expect(Calendar.current.isDate(vm.datePickerSelection, inSameDayAs: now))
        #expect(vm.monthScope?.contains(vm.datePickerSelection) == true)

        let target = try #require(
            Calendar.current.date(byAdding: .month, value: 2, to: now)
        )
        let targetComponents = Calendar.current.dateComponents([.year, .month], from: target)
        let targetYear = try #require(targetComponents.year)
        let targetMonth = try #require(targetComponents.month)
        vm.selectChip(.month(year: targetYear, month: targetMonth))

        vm.selectPortion(.specificDate)

        let seedComponents = Calendar.current.dateComponents(
            [.year, .month, .day],
            from: vm.datePickerSelection
        )
        #expect(vm.selectedDate == nil)
        #expect(vm.datePickerSelection == vm.datePickerSeedDate)
        #expect(seedComponents.year == targetYear)
        #expect(seedComponents.month == targetMonth)
        #expect(seedComponents.day == 1)
        #expect(vm.monthScope?.contains(vm.datePickerSelection) == true)
    }

    // MARK: - Invariant

    @Test func specificDatePortionKeepsSelectedDateInsideChipMonth() throws {
        let chips: [(year: Int, month: Int)] = [
            (2026, 11), (2026, 12), (2027, 1), (2026, 2), (2024, 2)
        ]

        for (year, month) in chips {
            let vm = makeViewModel()
            vm.selectChip(.month(year: year, month: month))

            vm.selectPortion(.specificDate)

            #expect(vm.selectedDate == nil, "selectPortion picked a day for \(year)-\(month)")

            let explicitDay = try makeDate(year, month, 17)
            for picked in [vm.datePickerSeedDate, explicitDay] {
                vm.selectSpecificDate(picked)

                let stored = try #require(vm.selectedDate, "no date for \(year)-\(month)")
                let storedComponents = Calendar.current.dateComponents([.year, .month], from: stored)
                #expect(storedComponents.year == year, "year drifted for \(year)-\(month)")
                #expect(storedComponents.month == month, "month drifted for \(year)-\(month)")
                #expect(
                    vm.monthScope?.contains(stored) == true,
                    "picked date outside scope for \(year)-\(month)"
                )
                #expect(vm.isSpecificDateSelectionIncomplete == false)
            }
        }
    }

    @Test func datePickerSelectionFallsBackToSeedInsideScope() throws {
        let vm = makeViewModel()
        vm.selectChip(.month(year: 2024, month: 2))
        #expect(vm.selectedDate == nil)

        let scope = try #require(vm.monthScope)
        let seed = vm.datePickerSeedDate

        #expect(vm.datePickerSelection == seed)
        #expect(scope.contains(vm.datePickerSelection))
    }

    // MARK: - Server Contract

    @Test func specificDateSelectionSerializesPickedComponents() {
        let selection = TodoDateSelection(
            kind: .month,
            year: 2026,
            month: 7,
            portion: .date,
            day: 17
        )

        let values = selection.jsonValues

        #expect(values["kind"] as? String == "month")
        #expect(values["year"] as? Int == 2026)
        #expect(values["month"] as? Int == 7)
        #expect(values["portion"] as? String == "date")
        #expect(values["day"] as? Int == 17)
    }
}
