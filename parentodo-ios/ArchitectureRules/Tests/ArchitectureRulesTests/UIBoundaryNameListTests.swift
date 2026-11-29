import XCTest
@testable import architecture_check

// The lists are written out here on purpose: a renamed or dropped entry in LayerConfig+UI.swift turns one of these red.
final class UIBoundaryNameListTests: XCTestCase {
    private func expectEachRed(
        _ rule: String, at path: String, _ names: [String], _ make: (String) -> String, expected: Int = 1
    ) throws {
        for name in names {
            try expectCount(expected, rule, at: path, make(name))
        }
    }

    func testGuideTypesAreRedInViews() throws {
        let names = ["GuideLoader", "GuideItem", "GuideCreationItems", "GuideCreatePlan", "GuideAnchorKind", "GuideRecord"]
        try expectEachRed("UI_NO_GUIDE_STATE", at: "Views/X.swift", names, {
            "struct S { let a: [\($0)]; func f() { _ = \($0).make() } }"
        }, expected: 2)
    }

    func testGuideAnchorPrefixMatchesAndNeighboursDoNot() throws {
        try expectCount(2, "UI_NO_GUIDE_STATE", at: "Views/X.swift", "struct S { let a: GuideAnchor; let b: GuideAnchorKind }")
        try expectCount(0, "UI_NO_GUIDE_STATE", at: "Views/X.swift", "struct S { let a: GuideItems; let b: GuideRecords; let c: AGuideAnchor }")
    }

    func testGuideStateNamesAreRedInViews() throws {
        let names = [
            "activeGuides", "availableGuides", "guideSubscriptions", "guideId", "subscriptionId", "isApplicable",
            "selectedGuides", "guideUpgradeNotice", "guideEndedNotice", "updateMemberBirthDate",
        ]
        try expectEachRed("UI_NO_GUIDE_STATE", at: "Views/X.swift", names) { "struct S { func f() { _ = store.\($0) } }" }
    }

    func testGuideStateNameAsAKeyPathIsRed() throws {
        try expectCount(1, "UI_NO_GUIDE_STATE", at: "ViewModels/X.swift", "struct S { func f() { _ = items.map(\\.guideId) } }")
    }

    func testDomainCalculatorTypesAreRedInViews() throws {
        let names = ["ScheduleResolver", "ScheduleShiftService", "ScheduleShiftReplay", "TrackClassifier", "PromotionEngine"]
        try expectEachRed("UI_NO_DOMAIN_CALC", at: "Views/X.swift", names, {
            "struct S { let a: \($0); func f() { _ = \($0).run() } }"
        }, expected: 2)
    }

    func testWindowReadsAreRedInViews() throws {
        try expectEachRed("UI_NO_DOMAIN_CALC", at: "Views/X.swift", ["windowStart", "windowEnd"]) {
            "struct S { func f() { _ = todo.\($0) } }"
        }
    }

    // Mutant: a key path is not a member access node.
    func testWindowKeyPathIsRedInAViewModel() throws {
        try expectCount(1, "UI_NO_DOMAIN_CALC", at: "ViewModels/X.swift", "struct S { func f() { _ = todos.map(\\.windowEnd) } }")
        try expectCount(1, "UI_NO_DOMAIN_CALC", at: "ViewModels/X.swift", "struct S { func f() { _ = todos.map(\\Todo.windowEnd) } }")
    }

    func testKeyPathWidenedMemberRuleKeepsBaseNamedRulesUnchanged() throws {
        try expectCount(0, "CLOCK_DEVICE_ONLY_IN_APP", at: "Views/X.swift", "struct S { func f() { _ = clocks.map(\\.device) } }")
        try expectCount(1, "CLOCK_DEVICE_ONLY_IN_APP", at: "Views/X.swift", "struct S { func f() { _ = AppClock.device } }")
    }

    func testLabeledDateCallsAreRedInViews() throws {
        let calls = [
            "calendar.date(byAdding: .day, value: 1, to: d)", "calendar.date(from: parts)",
            "calendar.dateComponents([.day], from: a, to: b)", "calendar.dateComponents(in: zone, from: d)",
            "calendar.component(.year, from: d)", "calendar.startOfDay(for: d)", "daysBetween(a, b)",
            "offset.applyingAsSingleTodoOffset(to: d, calendar: c)",
        ]
        try expectEachRed("UI_NO_DOMAIN_CALC", at: "Views/X.swift", calls) { "struct S { func f() { _ = \($0) } }" }
    }

    func testOtherCallsWithTheSameNamesAreNotRed() throws {
        for call in [
            "calendar.date(setting: 1)", "calendar.component(.year, of: d, from: e)",
            "calendar.startOfDay(after: d)", "formatter.string(from: d)", "Text(label(date: d))",
        ] {
            try expectCount(0, "UI_NO_DOMAIN_CALC", at: "Views/X.swift", "struct S { func f() { _ = \(call) } }")
        }
    }

    func testRepositoryTypesAreRedInViews() throws {
        let names = [
            "AuthRepositoryProtocol", "UserRepositoryProtocol", "FamilyRepositoryProtocol", "TodoRepositoryProtocol",
            "GeoRepositoryProtocol", "AccountReauthenticating", "TodoServerMutationAPI", "TodoLifecycleAPIClient",
            "TodoSyncStorage", "UserRepository", "TodoRepository", "FamilyRepository", "AuthRepository", "GeoRepository",
        ]
        try expectEachRed("UI_NO_REPOSITORY", at: "Views/X.swift", names, { "struct S { let a: \($0); let b: [\($0)] }" }, expected: 2)
    }

    func testRepositoryNamesAreRedInEveryPosition() throws {
        let names = [
            "authRepository", "userRepository", "familyRepository", "todoRepository", "geoRepository",
            "familyRepo", "todoRepo", "userRepo",
        ]
        try expectEachRed("UI_NO_REPOSITORY", at: "Views/X.swift", names) { "struct S { func f() { _ = \($0).load() } }" }
        try expectEachRed("UI_NO_REPOSITORY", at: "Views/X.swift", names) { "struct S { func f() { _ = store.\($0) } }" }
        try expectEachRed("UI_NO_REPOSITORY", at: "Views/X.swift", names) { "struct S { func f() { _ = a.b.\($0).load() } }" }
    }

    func testBindingsLabelsAndParametersAreNotRepositorySites() throws {
        try expectCount(0, "UI_NO_REPOSITORY", at: "Views/X.swift", """
        struct S {
            func f(todoRepo: Int, userRepository value: Int) {
                let familyRepo = 1
                var geoRepository = 2
                _ = make(authRepository: 3)
            }
        }
        """)
    }

    func testQualifiedAndGenericTypeNamesCountOnce() throws {
        try expectCount(1, "UI_NO_GUIDE_STATE", at: "Views/X.swift", "struct S { let a: Models.GuideItem }")
        try expectCount(1, "UI_NO_GUIDE_STATE", at: "Views/X.swift", "struct S { let a: Result<GuideRecord, Error> }")
        try expectCount(1, "UI_NO_GUIDE_STATE", at: "Views/X.swift", "struct S { func f(_ any: Any) { _ = any as? GuideItem } }")
        try expectCount(0, "UI_NO_GUIDE_STATE", at: "Views/X.swift", "struct S { let a: GuideItem.Kind }".replacingOccurrences(of: "GuideItem", with: "Other"))
    }

    func testDeclaringATypeWithAListedNameIsNotAReference() throws {
        try expectCount(0, "UI_NO_GUIDE_STATE", at: "Views/X.swift", "struct GuideItem {}\nenum GuideLoader {}")
        try expectCount(0, "UI_NO_REPOSITORY", at: "Views/X.swift", "protocol TodoRepositoryProtocol {}\nfinal class UserRepository {}")
    }
}
