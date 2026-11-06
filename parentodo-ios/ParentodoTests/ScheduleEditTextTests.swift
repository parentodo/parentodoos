import Testing
import Foundation
@testable import Parentodo

@Suite("ScheduleEditViewModel — delta and confirmation text")
struct ScheduleEditTextTests {
    @Test("deltaDescription for days")
    @MainActor func deltaDescriptionDays() {
        let vm = makeVM()
        vm.adjustDays(3)
        #expect(vm.deltaDescription.contains(localizedPeriod(days: 3)))
        #expect(vm.deltaDescription.contains(localizedDirection(forward: true)))
    }

    @Test("deltaDescription for negative days")
    @MainActor func deltaDescriptionNegativeDays() {
        let vm = makeVM()
        vm.adjustDays(-2)
        #expect(vm.deltaDescription.contains(localizedPeriod(days: 2)))
        #expect(vm.deltaDescription.contains(localizedDirection(forward: false)))
    }

    @Test("deltaDescription for 1 day uses localized singular day")
    @MainActor func deltaDescriptionOneDay() {
        let vm = makeVM()
        vm.adjustDays(1)
        #expect(vm.deltaDescription.contains(localizedPeriod(days: 1)))
    }

    @Test("deltaDescription for weeks")
    @MainActor func deltaDescriptionWeeks() {
        let vm = makeVM()
        vm.adjustWeeks(2)
        #expect(vm.deltaDescription.contains(localizedPeriod(days: 14)))
    }

    @Test("deltaDescription for weeks + days")
    @MainActor func deltaDescriptionWeeksAndDays() {
        let vm = makeVM()
        vm.adjustWeeks(1)
        vm.adjustDays(3)
        #expect(vm.deltaDescription.contains(localizedPeriod(days: 10)))
    }

    @Test("deltaDescription empty when no changes")
    @MainActor func deltaDescriptionEmpty() {
        let vm = makeVM()
        #expect(vm.deltaDescription == "")
    }

    @Test("shiftConfirmText includes todo title and direction")
    @MainActor func shiftConfirmText() {
        let vm = makeVM()
        vm.adjustDays(7)
        let text = vm.shiftConfirmText
        #expect(text.contains("예방접종"))
        #expect(text.contains(localizedDirection(forward: true)))
        #expect(text == localizedShiftConfirmText(
            title: "예방접종",
            period: localizedPeriod(days: 7),
            direction: localizedDirection(forward: true)
        ))
    }

    @Test("shiftConfirmText uses localized confirmation template")
    @MainActor func localizedConfirmTemplate() {
        let vm = makeVM()
        vm.adjustDays(1)
        #expect(vm.shiftConfirmText == localizedShiftConfirmText(
            title: "예방접종",
            period: localizedPeriod(days: 1),
            direction: localizedDirection(forward: true)
        ))
    }

}
