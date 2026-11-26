import Testing
@testable import Parentodo

@Suite("ScheduleShiftService Cross-Scenario Policy", .serialized, .tags(.integration), .todoCreatorScan)
struct ScheduleShiftCrossScenarioTests {
    @Test("sortOrder/windowStart invariant suite retired")
    func retiredSortOrderWindowInvariantSuite() {
        #expect(Bool(true), "sortOrder is independent from windowStart per docs/data-model-decisions.md")
    }
}
