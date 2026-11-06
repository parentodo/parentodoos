import Testing
@testable import Parentodo

@Suite("TimeCategory")
struct TimeCategoryTests {

    @Test("All cases have non-empty displayName")
    func displayNameNotEmpty() {
        for category in TimeCategory.allCases {
            #expect(!category.displayName.isEmpty)
        }
    }

    @Test("dateLabel returns value only for today and tomorrow")
    func dateLabelOnlyTodayTomorrow() {
        #expect(TimeCategory.today.dateLabel != nil)
        #expect(TimeCategory.tomorrow.dateLabel != nil)
        #expect(TimeCategory.thisWeek.dateLabel == nil)
        #expect(TimeCategory.future.dateLabel == nil)
    }

    @Test("id matches rawValue")
    func idIsRawValue() {
        for category in TimeCategory.allCases {
            #expect(category.id == category.rawValue)
        }
    }

    @Test("allCases count", arguments: [TimeCategory.allCases])
    func caseCount(cases: [TimeCategory]) {
        #expect(cases.count == 9)
    }
}

// MARK: - HardcodedData Tests
