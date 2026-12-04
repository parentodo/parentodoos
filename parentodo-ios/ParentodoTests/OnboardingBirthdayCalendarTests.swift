import Foundation
import Testing
@testable import Parentodo

@Suite("Onboarding birthday on non-Gregorian device calendars")
struct OnboardingBirthdayCalendarTests {

    @Test(arguments: [
        (Calendar.Identifier.gregorian, "en_US"),
        (.buddhist, "th_TH@calendar=buddhist"),
        (.japanese, "ja_JP@calendar=japanese"),
        (.islamicUmmAlQura, "ar_SA@calendar=islamic-umalqura")
    ])
    @MainActor func childBirthdayKeepsItsGregorianDate(identifier: Calendar.Identifier, locale: String) throws {
        var device = Calendar(identifier: identifier)
        device.locale = Locale(identifier: locale)
        device.timeZone = .current
        let service = FamilyOnboardingService(
            familyRepository: MockFamilyRepository(),
            userRepository: MockUserRepository(),
            store: FamilyDataStore(todoRepo: MockTodoRepository(), calendar: { device })
        )

        let input = try #require(service.childInputs(from: [
            Child(name: "Yu", birthday: "2024/03/05", gender: .male, avatarStyle: .baby)
        ]).first)

        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .current
        let parts = gregorian.dateComponents([.year, .month, .day], from: input.birthDate)
        #expect([parts.year, parts.month, parts.day] == [2024, 3, 5])
    }
}
