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
        let vm = OnboardingFlowViewModel(
            userRepository: MockUserRepository(),
            familyRepository: MockFamilyRepository(),
            familyDataStore: FamilyDataStore(todoRepo: MockTodoRepository()),
            inviteToken: nil,
            inviteFamilyId: nil
        )
        let state = OnboardingState()
        state.children = [Child(name: "Yu", birthday: "2024/03/05", gender: .male, avatarStyle: .baby)]

        let input = try #require(vm.buildChildInputs(from: state, calendar: device).first)

        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .current
        let parts = gregorian.dateComponents([.year, .month, .day], from: input.birthDate)
        #expect([parts.year, parts.month, parts.day] == [2024, 3, 5])
    }
}
