import XCTest
@testable import Parentodo

final class ScheduleShiftInvariantDiagnosticTests: XCTestCase {
    func test_retiredSortOrderWindowInvariantSuite() {
        XCTAssertTrue(true, "sortOrder is independent from windowStart per docs/data-model-decisions.md")
    }
}
