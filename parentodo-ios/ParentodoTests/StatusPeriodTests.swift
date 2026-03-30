import Testing
@testable import Parentodo

@Suite("StatusPeriod")
struct StatusPeriodTests {

    @Test("all cases have non-empty rawValue")
    func nonEmptyRawValues() {
        for period in StatusPeriod.allCases {
            #expect(!period.rawValue.isEmpty)
        }
    }

    @Test("id matches rawValue")
    func idIsRawValue() {
        for period in StatusPeriod.allCases {
            #expect(period.id == period.rawValue)
        }
    }

    @Test("case count is 4")
    func caseCount() {
        #expect(StatusPeriod.allCases.count == 4)
    }

    @Test("specific case values")
    func specificValues() {
        #expect(StatusPeriod.all.rawValue == "All Time")
        #expect(StatusPeriod.thisYear.rawValue == "This Year")
        #expect(StatusPeriod.thisMonth.rawValue == "This Month")
        #expect(StatusPeriod.thisWeek.rawValue == "This Week")
    }
}

// MARK: - OptionChip Additional Tests

@Suite("OptionChip Additional")
struct OptionChipAdditionalTests {

    @Test("id matches rawValue")
    func idIsRawValue() {
        for chip in OptionChip.allCases {
            #expect(chip.id == chip.rawValue)
        }
    }

    @Test("all chips have non-empty rawValue")
    func nonEmptyRawValues() {
        for chip in OptionChip.allCases {
            #expect(!chip.rawValue.isEmpty)
        }
    }

    @Test("all chips have non-empty icon")
    func nonEmptyIcons() {
        for chip in OptionChip.allCases {
            #expect(!chip.icon.isEmpty)
        }
    }

    @Test("specific chip values")
    func specificValues() {
        #expect(OptionChip.memo.rawValue == "Memo")
        #expect(OptionChip.photo.rawValue == "Photo")
        #expect(OptionChip.repeatOption.rawValue == "Repeat")
        #expect(OptionChip.reminder.rawValue == "Reminder")
    }
}

// MARK: - MainTab Additional Tests

@Suite("MainTab Additional")
struct MainTabAdditionalTests {

    @Test("all tabs have distinct rawValues")
    func distinctRawValues() {
        let rawValues = MainTab.allCases.map(\.rawValue)
        let unique = Set(rawValues)
        #expect(rawValues.count == unique.count)
    }

    @Test("all tabs have distinct titles")
    func distinctTitles() {
        let titles = MainTab.allCases.map(\.title)
        let unique = Set(titles)
        #expect(titles.count == unique.count)
    }

    @Test("all tabs have distinct icons")
    func distinctIcons() {
        let icons = MainTab.allCases.map(\.icon)
        let unique = Set(icons)
        #expect(icons.count == unique.count)
    }
}
