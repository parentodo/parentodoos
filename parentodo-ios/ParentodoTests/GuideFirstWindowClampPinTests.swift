import XCTest
@testable import Parentodo

/// M-GUIDE F1 (design-mguide-v2 plan step 1, rule GR-02a / DC-CLAMP): a {year 1, month 2} distance from Feb 29.
/// The contract adds the year and the month first and clamps once (2025-04-29). ScheduleResolver.resolve hands the
/// whole DateComponents to Calendar.date(byAdding:), which clamps after the year (2025-02-28) and again after the
/// month, so creation lands a day early. ScheduleShiftReplay.baselineWindow already clamps once.
/// This pins the difference as it is today. Seam GS3 (one adder for both paths) makes resolve equal the baseline;
/// that change must update this test to assert equality.
final class GuideFirstWindowClampPinTests: XCTestCase {
    private let rule = ScheduleRule(
        distance: DateComponents(year: 1, month: 2),
        windowDuration: .components(DateComponents(month: 1))
    )

    private func anchor() throws -> Date {
        try XCTUnwrap(CivilDatePolicy.parse("2024-02-29"))
    }

    func test_resolveClampsTwiceFromFeb29_creationWindowToday() throws {
        let window = ScheduleResolver.resolve(
            anchor: try anchor(),
            rule: rule,
            timeZone: CivilDatePolicy.calendar.timeZone
        )

        XCTAssertEqual(window.windowStart, "2025-04-28")
        XCTAssertEqual(window.windowEnd, "2025-05-27")
        XCTAssertEqual(window.precision, .month)
    }

    func test_baselineClampsOnceFromFeb29_contractWindow() throws {
        let window = ScheduleShiftReplay.baselineWindow(anchor: try anchor(), rule: rule)

        XCTAssertEqual(window.windowStart, "2025-04-29")
        XCTAssertEqual(window.windowEnd, "2025-05-28")
        XCTAssertEqual(window.precision, .month)
    }

    func test_creationAndBaselineDisagreeFromFeb29() throws {
        let created = ScheduleResolver.resolve(
            anchor: try anchor(),
            rule: rule,
            timeZone: CivilDatePolicy.calendar.timeZone
        )
        let baseline = ScheduleShiftReplay.baselineWindow(anchor: try anchor(), rule: rule)

        XCTAssertNotEqual(created.windowStart, baseline.windowStart)
        XCTAssertNotEqual(created.windowEnd, baseline.windowEnd)
    }
}
