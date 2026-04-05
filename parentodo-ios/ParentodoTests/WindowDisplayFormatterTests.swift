import Testing
import Foundation
@testable import Parentodo

// MARK: - derivePattern Tests

@Suite("WindowDisplayFormatter.derivePattern")
struct DerivePatternTests {

    @Test("Day precision → exactDate")
    func dayPrecision() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-11-25", windowEnd: "2026-11-25", precision: .day
        )
        #expect(p == .exactDate(year: 2026, month: 11, day: 25))
    }

    @Test("Year precision → yearOnly")
    func yearPrecision() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2027-01-01", windowEnd: "2027-12-31", precision: .year
        )
        #expect(p == .yearOnly(year: 2027))
    }

    @Test("Month precision, same month → singleMonth")
    func singleMonth() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-10-01", windowEnd: "2026-10-31", precision: .month
        )
        #expect(p == .singleMonth(year: 2026, month: 10))
    }

    @Test("Month precision, different months → monthRange")
    func monthRange() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-05-01", windowEnd: "2026-06-30", precision: .month
        )
        #expect(p == .monthRange(year: 2026, startMonth: 5, endMonth: 6))
    }

    @Test("Week precision → weekOfMonth with correct week number")
    func weekOfMonth() {
        // day 8 → (8-1)/7+1 = 2nd week
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2027-05-08", windowEnd: "2027-05-14", precision: .week
        )
        #expect(p == .weekOfMonth(year: 2027, month: 5, week: 2))
    }

    @Test("Week precision, day 1 → 1st week")
    func weekOfMonthFirstWeek() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-09-01", windowEnd: "2026-09-07", precision: .week
        )
        #expect(p == .weekOfMonth(year: 2026, month: 9, week: 1))
    }

    @Test("Period precision, 5 days → periodDays")
    func periodDays() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-11-25", windowEnd: "2026-11-30", precision: .period
        )
        #expect(p == .periodDays(year: 2026, month: 11, day: 25, days: 5))
    }

    @Test("Period precision, 14 days → periodWeeks(2)")
    func periodWeeks() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2027-01-06", windowEnd: "2027-01-20", precision: .period
        )
        #expect(p == .periodWeeks(year: 2027, month: 1, day: 6, weeks: 2))
    }

    @Test("Period precision, 7 days → periodWeeks(1)")
    func periodOneWeek() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-05-10", windowEnd: "2026-05-17", precision: .period
        )
        #expect(p == .periodWeeks(year: 2026, month: 5, day: 10, weeks: 1))
    }

    @Test("Period precision, 10 days → periodDays (not divisible by 7)")
    func periodTenDays() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-08-15", windowEnd: "2026-08-25", precision: .period
        )
        #expect(p == .periodDays(year: 2026, month: 8, day: 15, days: 10))
    }

    @Test("MonthPortion precision, day 1 → early")
    func monthPortionEarly() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-10-01", windowEnd: "2026-10-10", precision: .monthPortion
        )
        #expect(p == .monthPortion(year: 2026, month: 10, portion: .early))
    }

    @Test("MonthPortion precision, day 11 → mid")
    func monthPortionMid() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-10-11", windowEnd: "2026-10-20", precision: .monthPortion
        )
        #expect(p == .monthPortion(year: 2026, month: 10, portion: .mid))
    }

    @Test("MonthPortion precision, day 21 → late")
    func monthPortionLate() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-10-21", windowEnd: "2026-10-31", precision: .monthPortion
        )
        #expect(p == .monthPortion(year: 2026, month: 10, portion: .late))
    }

    @Test("Invalid ISO string → nil")
    func invalidInput() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "not-a-date", windowEnd: "2026-01-01", precision: .day
        )
        #expect(p == nil)
    }
}

// MARK: - format Tests (Korean)

@Suite("WindowDisplayFormatter.format — Korean")
struct FormatKoreanTests {

    private let ko = Locale(identifier: "ko_KR")
    private let thisYear = WindowDisplayFormatter.currentYearCached
    private let futureYear = 2037

    @Test("singleMonth, current year → '10월중'")
    func singleMonthCurrentYear() {
        let s = WindowDisplayFormatter.format(
            .singleMonth(year: thisYear, month: 10),
            currentYear: thisYear, locale: ko
        )
        #expect(s == "10월중")
    }

    @Test("singleMonth, future year → '2037. 10월중'")
    func singleMonthFutureYear() {
        let s = WindowDisplayFormatter.format(
            .singleMonth(year: futureYear, month: 10),
            currentYear: thisYear, locale: ko
        )
        #expect(s == "2037. 10월중")
    }

    @Test("monthRange → '5월~6월중'")
    func monthRange() {
        let s = WindowDisplayFormatter.format(
            .monthRange(year: thisYear, startMonth: 5, endMonth: 6),
            currentYear: thisYear, locale: ko
        )
        #expect(s == "5월~6월중")
    }

    @Test("weekOfMonth → '5월 2째주'")
    func weekOfMonth() {
        let s = WindowDisplayFormatter.format(
            .weekOfMonth(year: thisYear, month: 5, week: 2),
            currentYear: thisYear, locale: ko
        )
        #expect(s == "5월 2째주")
    }

    @Test("periodDays → '11/25부터 5일간'")
    func periodDays() {
        let s = WindowDisplayFormatter.format(
            .periodDays(year: thisYear, month: 11, day: 25, days: 5),
            currentYear: thisYear, locale: ko
        )
        #expect(s == "11/25부터 5일간")
    }

    @Test("periodWeeks → '1/6부터 2주간'")
    func periodWeeks() {
        let s = WindowDisplayFormatter.format(
            .periodWeeks(year: thisYear, month: 1, day: 6, weeks: 2),
            currentYear: thisYear, locale: ko
        )
        #expect(s == "1/6부터 2주간")
    }

    @Test("monthPortion early → '10월 초'")
    func monthPortionEarly() {
        let s = WindowDisplayFormatter.format(
            .monthPortion(year: thisYear, month: 10, portion: .early),
            currentYear: thisYear, locale: ko
        )
        #expect(s == "10월 초")
    }

    @Test("monthPortion mid → '10월 중'")
    func monthPortionMid() {
        let s = WindowDisplayFormatter.format(
            .monthPortion(year: thisYear, month: 10, portion: .mid),
            currentYear: thisYear, locale: ko
        )
        #expect(s == "10월 중")
    }

    @Test("monthPortion late → '10월 말'")
    func monthPortionLate() {
        let s = WindowDisplayFormatter.format(
            .monthPortion(year: thisYear, month: 10, portion: .late),
            currentYear: thisYear, locale: ko
        )
        #expect(s == "10월 말")
    }

    @Test("exactDate, current year → 'M/D (요일)'")
    func exactDateCurrentYear() {
        // 2026-11-25 is Wednesday → 수
        let s = WindowDisplayFormatter.format(
            .exactDate(year: 2026, month: 11, day: 25),
            currentYear: 2026, locale: ko
        )
        #expect(s == "11/25 (수)")
    }

    @Test("exactDate, future year → '2037. M/D (요일)'")
    func exactDateFutureYear() {
        let s = WindowDisplayFormatter.format(
            .exactDate(year: futureYear, month: 3, day: 15),
            currentYear: thisYear, locale: ko
        )
        #expect(s.hasPrefix("2037. 3/15"))
    }

    @Test("yearOnly → '2027년'")
    func yearOnly() {
        let s = WindowDisplayFormatter.format(
            .yearOnly(year: 2027),
            currentYear: thisYear, locale: ko
        )
        #expect(s == "2027년")
    }
}

// MARK: - format Tests (English)

@Suite("WindowDisplayFormatter.format — English")
struct FormatEnglishTests {

    private let en = Locale(identifier: "en_US")
    private let thisYear = WindowDisplayFormatter.currentYearCached
    private let futureYear = 2037

    @Test("singleMonth → 'October'")
    func singleMonth() {
        let s = WindowDisplayFormatter.format(
            .singleMonth(year: thisYear, month: 10),
            currentYear: thisYear, locale: en
        )
        #expect(s == "October")
    }

    @Test("singleMonth, future year → '2037. October'")
    func singleMonthFutureYear() {
        let s = WindowDisplayFormatter.format(
            .singleMonth(year: futureYear, month: 10),
            currentYear: thisYear, locale: en
        )
        #expect(s == "2037. October")
    }

    @Test("monthRange → 'May–Jun'")
    func monthRange() {
        let s = WindowDisplayFormatter.format(
            .monthRange(year: thisYear, startMonth: 5, endMonth: 6),
            currentYear: thisYear, locale: en
        )
        #expect(s == "May–Jun")
    }

    @Test("weekOfMonth → '2nd week of May'")
    func weekOfMonth() {
        let s = WindowDisplayFormatter.format(
            .weekOfMonth(year: thisYear, month: 5, week: 2),
            currentYear: thisYear, locale: en
        )
        #expect(s == "2nd week of May")
    }

    @Test("periodDays → 'Nov 25, ~5 days'")
    func periodDays() {
        let s = WindowDisplayFormatter.format(
            .periodDays(year: thisYear, month: 11, day: 25, days: 5),
            currentYear: thisYear, locale: en
        )
        #expect(s == "Nov 25, ~5 days")
    }

    @Test("monthPortion early → 'early Oct'")
    func monthPortionEarly() {
        let s = WindowDisplayFormatter.format(
            .monthPortion(year: thisYear, month: 10, portion: .early),
            currentYear: thisYear, locale: en
        )
        #expect(s == "early Oct")
    }

    @Test("monthPortion mid → 'mid Oct'")
    func monthPortionMid() {
        let s = WindowDisplayFormatter.format(
            .monthPortion(year: thisYear, month: 10, portion: .mid),
            currentYear: thisYear, locale: en
        )
        #expect(s == "mid Oct")
    }

    @Test("monthPortion late → 'late Oct'")
    func monthPortionLate() {
        let s = WindowDisplayFormatter.format(
            .monthPortion(year: thisYear, month: 10, portion: .late),
            currentYear: thisYear, locale: en
        )
        #expect(s == "late Oct")
    }

    @Test("periodDays singular → 'Nov 25, ~1 day'")
    func periodDaysSingular() {
        let s = WindowDisplayFormatter.format(
            .periodDays(year: thisYear, month: 11, day: 25, days: 1),
            currentYear: thisYear, locale: en
        )
        #expect(s == "Nov 25, ~1 day")
    }

    @Test("periodWeeks → 'Jan 6, ~2 weeks'")
    func periodWeeks() {
        let s = WindowDisplayFormatter.format(
            .periodWeeks(year: thisYear, month: 1, day: 6, weeks: 2),
            currentYear: thisYear, locale: en
        )
        #expect(s == "Jan 6, ~2 weeks")
    }

    @Test("periodWeeks singular → 'May 10, ~1 week'")
    func periodWeeksSingular() {
        let s = WindowDisplayFormatter.format(
            .periodWeeks(year: thisYear, month: 5, day: 10, weeks: 1),
            currentYear: thisYear, locale: en
        )
        #expect(s == "May 10, ~1 week")
    }

    @Test("yearOnly → '2027'")
    func yearOnly() {
        let s = WindowDisplayFormatter.format(
            .yearOnly(year: 2027),
            currentYear: thisYear, locale: en
        )
        #expect(s == "2027")
    }
}

// MARK: - format Tests (Japanese)

@Suite("WindowDisplayFormatter.format — Japanese")
struct FormatJapaneseTests {

    private let ja = Locale(identifier: "ja_JP")
    private let thisYear = WindowDisplayFormatter.currentYearCached

    @Test("singleMonth → '10月頃'")
    func singleMonth() {
        let s = WindowDisplayFormatter.format(
            .singleMonth(year: thisYear, month: 10),
            currentYear: thisYear, locale: ja
        )
        #expect(s == "10月頃")
    }

    @Test("monthRange → '5月〜6月頃'")
    func monthRange() {
        let s = WindowDisplayFormatter.format(
            .monthRange(year: thisYear, startMonth: 5, endMonth: 6),
            currentYear: thisYear, locale: ja
        )
        #expect(s == "5月〜6月頃")
    }

    @Test("monthPortion early → '10月上旬'")
    func monthPortionEarly() {
        let s = WindowDisplayFormatter.format(
            .monthPortion(year: thisYear, month: 10, portion: .early),
            currentYear: thisYear, locale: ja
        )
        #expect(s == "10月上旬")
    }

    @Test("monthPortion mid → '10月中旬'")
    func monthPortionMid() {
        let s = WindowDisplayFormatter.format(
            .monthPortion(year: thisYear, month: 10, portion: .mid),
            currentYear: thisYear, locale: ja
        )
        #expect(s == "10月中旬")
    }

    @Test("monthPortion late → '10月下旬'")
    func monthPortionLate() {
        let s = WindowDisplayFormatter.format(
            .monthPortion(year: thisYear, month: 10, portion: .late),
            currentYear: thisYear, locale: ja
        )
        #expect(s == "10月下旬")
    }

    @Test("weekOfMonth → '5月第2週'")
    func weekOfMonth() {
        let s = WindowDisplayFormatter.format(
            .weekOfMonth(year: thisYear, month: 5, week: 2),
            currentYear: thisYear, locale: ja
        )
        #expect(s == "5月第2週")
    }

    @Test("periodDays → '11/25〜5日間'")
    func periodDays() {
        let s = WindowDisplayFormatter.format(
            .periodDays(year: thisYear, month: 11, day: 25, days: 5),
            currentYear: thisYear, locale: ja
        )
        #expect(s == "11/25〜5日間")
    }

    @Test("periodWeeks → '1/6〜2週間'")
    func periodWeeks() {
        let s = WindowDisplayFormatter.format(
            .periodWeeks(year: thisYear, month: 1, day: 6, weeks: 2),
            currentYear: thisYear, locale: ja
        )
        #expect(s == "1/6〜2週間")
    }

    @Test("exactDate → 'M/D (曜日)'")
    func exactDate() {
        // 2026-11-25 is Wednesday → 水
        let s = WindowDisplayFormatter.format(
            .exactDate(year: 2026, month: 11, day: 25),
            currentYear: 2026, locale: ja
        )
        #expect(s == "11/25 (水)")
    }
}

// MARK: - Convenience API Tests

@Suite("WindowDisplayFormatter convenience API")
struct ConvenienceAPITests {

    private let ko = Locale(identifier: "ko_KR")

    @Test("format(windowStart:windowEnd:precision:) end-to-end")
    func formatFromFields() {
        let s = WindowDisplayFormatter.format(
            windowStart: "2026-10-01",
            windowEnd: "2026-10-31",
            precision: .month,
            currentYear: 2026,
            locale: ko
        )
        #expect(s == "10월중")
    }

    @Test("format(ResolvedWindow) end-to-end")
    func formatFromResolvedWindow() {
        let w = ResolvedWindow(
            windowStart: "2027-05-08",
            windowEnd: "2027-05-15",
            precision: .week,
            dueAt: nil
        )
        let s = WindowDisplayFormatter.format(w, currentYear: 2026, locale: ko)
        #expect(s == "2027. 5월 2째주")
    }

    @Test("Invalid input returns raw windowStart")
    func invalidFallback() {
        let s = WindowDisplayFormatter.format(
            windowStart: "bad",
            windowEnd: "bad",
            precision: .day,
            currentYear: 2026,
            locale: ko
        )
        #expect(s == "bad")
    }
}
