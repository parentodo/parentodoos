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

    private var march5th2027: Date {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .current
        return gregorian.date(from: DateComponents(year: 2027, month: 3, day: 5, hour: 12))!
    }

    @Test @MainActor func guideChildBirthDateIsGregorianOnBuddhistAndJapaneseDevices() {
        let buddhist = deviceCalendar(.buddhist, locale: "th_TH@calendar=buddhist")
        let japanese = deviceCalendar(.japanese, locale: "ja_JP@calendar=japanese")
        let buddhistStore = FamilyDataStore(calendar: { buddhist })
        let japaneseStore = FamilyDataStore(calendar: { japanese })

        #expect(buddhistStore.guides?.birthDateText(march5th2027) == "2027.3.5")
        #expect(japaneseStore.guides?.birthDateText(march5th2027) == "2027.3.5")
    }

    @Test func listExactDateIsGregorianOnNonGregorianLocales() {
        let islamic = WindowDisplayFormatter.format(
            .exactDate(year: 2027, month: 3, day: 5), currentYear: 2026,
            locale: Locale(identifier: "en_US@calendar=islamic-umalqura")
        )
        let buddhist = WindowDisplayFormatter.format(
            .exactDate(year: 2027, month: 3, day: 5), currentYear: 2026,
            locale: Locale(identifier: "th_TH@calendar=buddhist")
        )

        #expect(islamic == "Fri, 3/5/2027")
        #expect(buddhist.contains("2027"), "\(buddhist)")
        #expect(!buddhist.contains("2570"), "\(buddhist)")
    }

    @Test func homeDateLabelIsGregorianOnAnIslamicDevice() {
        let islamic = deviceCalendar(.islamicUmmAlQura, locale: "en_US@calendar=islamic-umalqura")

        #expect(TimeCategory.dateLabelFormatter(deviceCalendar: islamic).string(from: march5th2027) == "Fri, 3/5")
    }

    @Test func siriSpokenDateIsGregorianOnNonGregorianDevices() {
        let islamic = deviceCalendar(.islamicUmmAlQura, locale: "en_US@calendar=islamic-umalqura")
        let buddhist = deviceCalendar(.buddhist, locale: "th_TH@calendar=buddhist")

        for device in [islamic, buddhist] {
            let spoken = SiriDialog.spokenDate(march5th2027, spoken: "Pay the school fee", deviceCalendar: device)
            #expect(spoken.contains("2027"), "\(device.identifier): \(spoken)")
        }
    }
}
