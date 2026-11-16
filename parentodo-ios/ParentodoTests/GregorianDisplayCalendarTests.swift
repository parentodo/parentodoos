import Foundation
import Testing
@testable import Parentodo

@Suite("Gregorian display on non-Gregorian device calendars")
struct GregorianDisplayCalendarTests {

    private func deviceCalendar(_ identifier: Calendar.Identifier, locale: String) -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.locale = Locale(identifier: locale)
        calendar.timeZone = .current
        return calendar
    }

    @Test func guideEntryMonthIsNamedInGregorianOnAnIslamicDevice() {
        let english = deviceCalendar(.islamicUmmAlQura, locale: "en_US@calendar=islamic-umalqura")
        let arabic = deviceCalendar(.islamicUmmAlQura, locale: "ar_SA@calendar=islamic-umalqura")

        #expect(english.gregorianMonthName(9) == "September")
        #expect(english.gregorianMonthName(1) == "January")
        #expect(english.gregorianMonthName(12) == "December")
        #expect(arabic.gregorianMonthName(9) == "سبتمبر")
        #expect(Set((1...12).map(arabic.gregorianMonthName)).count == 12)
    }

    @Test func guideEntryMonthIsUnchangedOnAGregorianDevice() {
        #expect(deviceCalendar(.gregorian, locale: "en_US").gregorianMonthName(9) == "September")
        #expect(deviceCalendar(.buddhist, locale: "th_TH@calendar=buddhist").gregorianMonthName(9) == "กันยายน")
    }
}
