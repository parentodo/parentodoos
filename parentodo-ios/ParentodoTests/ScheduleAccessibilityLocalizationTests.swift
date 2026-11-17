import Foundation
import Testing
@testable import Parentodo

@Suite("Schedule arrow localization")
struct ScheduleAccessibilityLocalizationTests {
    @Test(
        "schedule arrow labels put the step amount where each language reads it",
        arguments: [
            ("en", "1 week earlier", "1 week later"),
            ("ko", "1주 이전", "1주 이후"),
            ("ja", "1週前", "1週後")
        ]
    )
    func scheduleArrowLabelWordOrder(language: String, earlier: String, later: String) throws {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
        let bundle = try #require(Bundle(path: path))
        func text(_ key: String) -> String {
            bundle.localizedString(forKey: key, value: "__missing__", table: "Guides")
        }
        let amount = text("schedule.step.week")
        #expect(String(format: text("schedule.accessibility.earlier"), amount) == earlier)
        #expect(String(format: text("schedule.accessibility.later"), amount) == later)
    }

    @Test("the arrow label is the localized format, not two strings joined in English order")
    @MainActor
    func scheduleArrowLabelUsesFormat() {
        let amount = "1 week"
        #expect(ScheduleStepperRow.arrowAccessibilityLabel(amount: amount, later: false) == String(
            format: AppStrings.guides("schedule.accessibility.earlier", defaultValue: "__missing__"), amount
        ))
        #expect(ScheduleStepperRow.arrowAccessibilityLabel(amount: amount, later: true) == String(
            format: AppStrings.guides("schedule.accessibility.later", defaultValue: "__missing__"), amount
        ))
    }
}
