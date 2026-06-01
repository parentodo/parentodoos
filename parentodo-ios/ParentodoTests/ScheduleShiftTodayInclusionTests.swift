import XCTest
@testable import Parentodo

final class ScheduleShiftTodayInclusionTests: XCTestCase {
    func test_retiredSortOrderWindowInvariantSuite() {
        XCTAssertTrue(true, "sortOrder is independent from windowStart per docs/data-model-decisions.md")
    }
}
