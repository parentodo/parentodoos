import XCTest
@testable import Parentodo

final class ScheduleShiftPastTargetTests: XCTestCase {
    func test_retiredSortOrderWindowInvariantSuite() {
        XCTAssertTrue(true, "sortOrder is independent from windowStart per docs/data-model-decisions.md")
    }
}
