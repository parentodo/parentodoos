import XCTest
@testable import architecture_check

// Review round r1: allow paths that name a file, Guide state names, labeled date calls and `$`/`_` wrappers.
final class UIBoundaryRound3Tests: XCTestCase {
    // MARK: Allow paths that name a file match the file only

    func testAFileNameFollowedByMoreTextIsNotTheAllowedFile() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "App/AppState.swiftGuides.swift", "struct S { func f() { _ = s.activeGuides } }")
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "App/AppState.swiftCalc.swift", "struct S { func f() { _ = d.addingTimeInterval(1) } }")
        try expectRedHere("UI_NO_REPOSITORY", at: "App/Session.swiftRepo.swift", "struct S { func f() { _ = userRepository } }")
        try expectRedHere("UI_NO_REPOSITORY", at: "App/ParentodoApp.swiftRepo.swift", "struct S { func f() { _ = userRepository } }")
        try expectRedHere("UI_NO_STORE_EXTENSION", at: "Models/TodoMutationReadiness.swiftExtra.swift", "extension FamilyDataStore { func f() {} }")
    }

    func testTheNamedFileItselfIsGreen() throws {
        try expectGreen("UI_NO_GUIDE_STATE", at: "App/AppState.swift", "struct S { func f() { _ = s.activeGuides } }")
        try expectGreen("UI_NO_REPOSITORY", at: "App/Session.swift", "struct S { func f() { _ = userRepository } }")
        try expectGreen("UI_NO_STORE_EXTENSION", at: "Models/TodoMutationReadiness.swift", "extension FamilyDataStore { func f() {} }")
    }

    func testAFolderPrefixStillCoversEveryFileBelowIt() throws {
        try expectGreen("UI_NO_GUIDE_STATE", at: "Store/Deep/X.swift", "struct S { func f() { _ = s.activeGuides } }")
        try expectGreen("UI_NO_DOMAIN_CALC", at: "App/RescheduleCoordinator+Extra.swift", "struct S { func f() { _ = d.addingTimeInterval(1) } }")
    }

    func testAViewNextToAStateFileNameIsAStateFileNoLonger() throws {
        let found = try violations(at: "App/AppState.swiftView.swift", "struct X: View { var body: some View { EmptyView() } }")
        XCTAssertEqual(count("STATE_FILE_NO_VIEW", in: found), 0)
        try expectRedHere("UI_NO_GUIDE_STATE", at: "App/AppState.swiftView.swift", "struct X: View { func f() { _ = s.activeGuides } }")
    }

    // MARK: Guide state names

    func testFilterAndEndedNoticeGuideNamesAreRed() throws {
        for name in ["selectedFilterGuideIds", "guideEndedNotices"] {
            try expectCount(1, "UI_NO_GUIDE_STATE", at: "Views/X.swift", "struct S { func f() { _ = store.\(name) } }")
            try expectCount(1, "UI_NO_GUIDE_STATE", at: "ViewModels/X.swift", "struct S { func f() { _ = \(name) } }")
            try expectGreen("UI_NO_GUIDE_STATE", at: "Store/X.swift", "struct S { func f() { _ = store.\(name) } }")
        }
    }

    // MARK: Date calls

    private let moreDateCalls = [
        "Date" + "(timeIntervalSinceNow: 5)", "Date.init(timeIntervalSinceNow: 5)", "Date.init(timeInterval: 1, since: d)",
        "d.timeIntervalSinceNow", "cal.isDateInYesterday(d)", "cal.isDateInWeekend(d)", "cal.isDateInTomorrow(d)",
        "a.distance(to: b)", "cal.nextWeekend(startingAfter: d)",
        "cal.enumerateDates(startingAfter: d, matching: c, matchingPolicy: .nextTime) { _, _, _ in }",
        "cal.date(d, matchesComponents: c)", "cal.dateIntervalOfWeekend(containing: d)", "cal.addingCivilMonths(1, to: d)",
        "cal.civilDate(byAdding: .month, value: 1, to: d)", "cal.isDate(a, equalTo: b, toGranularity: .day)",
        "cal.date(bySetting: .hour, value: 9, of: d)", "d.addTimeInterval(5)", "DateComponents(calendar: cal, year: 2026).date",
        "DateComponents.init(year: 2026).date",
    ]

    func testMoreDateCallsAreRedInViewsAndGreenInStore() throws {
        for call in moreDateCalls {
            try expectCount(1, "UI_NO_DOMAIN_CALC", at: "Views/X.swift", "struct S { func f() { _ = \(call) } }")
            try expectGreen("UI_NO_DOMAIN_CALC", at: "Store/X.swift", "struct S { func f() { _ = \(call) } }")
        }
    }

    func testNeighboursOfTheMoreDateCallsStayGreen() throws {
        for call in [
            "cal.distance(from: a, to: b)", "x.date", "comps.date", "DateComponents(year: 1).month", "foo(1).date",
            "cal.nextWeekend(after: d)", "cal.isDateInSomething(d)", "Date(timeIntervalSince1970: 1)", ".init(timeInterval: 1, since: d)",
            "cal.date(matching: c)", "cal.civilDay(d)",
        ] {
            try expectCount(0, "UI_NO_DOMAIN_CALC", at: "Views/X.swift", "struct S { func f() { _ = \(call) } }")
        }
    }

    // MARK: Property wrapper names

    func testWrapperNamesAreRedLikeTheNameTheyWrap() throws {
        for name in ["$selectedGuides", "_selectedGuides", "$todoRepository", "_todoRepository", "$windowStart"] {
            let rule = name.contains("Guides") ? "UI_NO_GUIDE_STATE" : name.contains("Repository") ? "UI_NO_REPOSITORY" : "UI_NO_DOMAIN_CALC"
            try expectCount(1, rule, at: "Views/X.swift", "struct S { func f() { _ = \(name) } }")
            try expectCount(1, rule, at: "Views/X.swift", "struct S { func f() { _ = store.\(name) } }")
        }
    }

    func testUnrelatedUnderscoreAndDollarNamesStayGreen() throws {
        for name in ["_x", "_guideIdx", "$0", "$1", "__guideId", "$$guideId"] {
            try expectCount(0, "UI_NO_GUIDE_STATE", at: "Views/X.swift", "struct S { func f() { _ = \(name) } }")
        }
    }
}
