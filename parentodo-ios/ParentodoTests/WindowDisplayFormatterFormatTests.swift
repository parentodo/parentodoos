import Testing
import Foundation
@testable import Parentodo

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
        #expect(s == "10월 중")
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
