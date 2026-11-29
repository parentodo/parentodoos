import XCTest
@testable import architecture_check

// Inputs that a second attack on the UI boundary rules showed green and that must be red: names in backticks, aliases that
// wrap an engine type, a View behind a subscript or a refining protocol, and date calls the first name list missed.
final class UIBoundaryRound2Tests: XCTestCase {
    // MARK: Backtick-quoted names

    func testBacktickedEngineTypeInATypePositionIsRed() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "Views/X.swift", "struct S { let a: `GuideItem` }")
        try expectRedHere("UI_NO_GUIDE_STATE", at: "Views/X.swift", "struct S { let a: Models.`GuideItem` }")
        try expectRedHere("UI_NO_REPOSITORY", at: "Views/X.swift", "struct S { let a: `TodoRepository` }")
    }

    func testBacktickedIdentifierInAnExpressionIsRed() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "Views/X.swift", "struct S { func f() { _ = store.`guideId` } }")
        try expectRedHere("UI_NO_GUIDE_STATE", at: "Views/X.swift", "struct S { func f() { _ = `GuideLoader`() } }")
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "Views/X.swift", "struct S { func f() { _ = `windowStart` } }")
    }

    func testBacktickedCalleeIsRed() throws {
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "Views/X.swift", "struct S { func f() { _ = cal.`date`(byAdding: .day, value: 1, to: d) } }")
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "Views/X.swift", "struct S { func f() { _ = `daysBetween`(a, b) } }")
    }

    func testBacktickedExtensionTypeAndWhereClauseAreRed() throws {
        try expectRedHere("UI_NO_STORE_EXTENSION", at: "Views/X.swift", "extension `FamilyDataStore` { func f() {} }")
        try expectRedHere("UI_NO_STORE_EXTENSION", at: "Views/X.swift", "extension P where Self: `FamilyDataStore` { func f() {} }")
    }

    func testBacktickedAliasTargetIsRedInEveryFolder() throws {
        for path in ["Models/X.swift", "Store/X.swift", "Views/X.swift", "App/AppState.swift"] {
            try expectCount(1, "NO_ENGINE_TYPEALIAS", at: path, "typealias A = `FamilyDataStore`")
            try expectCount(1, "NO_ENGINE_TYPEALIAS", at: path, "typealias A = Models.`GuideLoader`")
            try expectCount(1, "NO_ENGINE_TYPEALIAS", at: path, "typealias A = `View`")
        }
    }

    func testBacktickedViewIsRedInAStateFileAndInAProtocol() throws {
        try expectCount(1, "STATE_FILE_NO_VIEW", at: "App/AppState.swift", "struct X: `View` { var body: some `View` { EmptyView() } }")
        try expectCount(1, "STATE_FILE_NO_VIEW", at: "App/AppState.swift", "struct X { func row() -> some `View` { EmptyView() } }")
        try expectCount(1, "NO_VIEW_REFINING_PROTOCOL", at: "Views/X.swift", "protocol P: `View` {}")
    }

    func testAWordThatIsOnlyAKeywordInBackticksStaysGreen() throws {
        let source = "struct S { var `default`: Int = 0; func f() -> Int { `default` } }"
        for ruleID in ["UI_NO_GUIDE_STATE", "UI_NO_DOMAIN_CALC", "UI_NO_REPOSITORY", "NO_ENGINE_TYPEALIAS", "STATE_FILE_NO_VIEW"] {
            try expectGreen(ruleID, at: "Views/X.swift", source)
            try expectGreen(ruleID, at: "App/AppState.swift", source)
        }
        try expectGreen("NO_ENGINE_TYPEALIAS", at: "Models/X.swift", "typealias A = `Other`")
    }

    // MARK: NO_ENGINE_TYPEALIAS wraps

    func testAliasThatWrapsAnEngineTypeIsRedInEveryFolder() throws {
        for path in ["Models/X.swift", "Store/X.swift", "Views/X.swift", "App/AppState.swift"] {
            for alias in [
                "typealias Items = [GuideItem]", "typealias M = Optional<GuideLoader>", "typealias M = GuideLoader.Type",
                "typealias M = () -> FamilyDataStore", "typealias M = [String: TodoRepository]",
                "typealias M<T> = Wrapper<FamilyDataStore>", "typealias M = (Int, GuideRecord)", "typealias M = [any View]",
                "typealias M = (FamilyDataStore) -> Void",
            ] {
                try expectCount(1, "NO_ENGINE_TYPEALIAS", at: path, alias)
            }
        }
    }

    func testAliasThatWrapsOnlyOtherTypesIsGreen() throws {
        for alias in [
            "typealias M = [Int]", "typealias M = Optional<Other>", "typealias M = () -> Void", "typealias M<T> = Wrapper<T>",
            "typealias M = [String: GuideItems]", "typealias M = Other.Type",
        ] {
            try expectCount(0, "NO_ENGINE_TYPEALIAS", at: "Models/X.swift", alias)
        }
    }

    // MARK: STATE_FILE_NO_VIEW and NO_VIEW_REFINING_PROTOCOL

    func testSubscriptReturningAViewIsRedInAStateFile() throws {
        for path in ["App/AppState.swift", "App/Session.swift", "App/RescheduleCoordinator+Scheduling.swift"] {
            try expectCount(1, "STATE_FILE_NO_VIEW", at: path, "struct S { subscript(i: Int) -> some View { Text(\"\") } }")
            try expectCount(1, "STATE_FILE_NO_VIEW", at: path, "struct S { subscript(i: Int) -> AnyView { AnyView(Text(\"\")) } }")
            try expectCount(1, "STATE_FILE_NO_VIEW", at: path, "struct S { subscript(i: Int) -> [any View] { [] } }")
        }
    }

    func testSubscriptThatReturnsNoViewOrSitsOutsideAStateFileIsGreen() throws {
        try expectGreen("STATE_FILE_NO_VIEW", at: "App/AppState.swift", "struct S { subscript(i: Int) -> Int { i } }")
        try expectGreen("STATE_FILE_NO_VIEW", at: "Views/X.swift", "struct S { subscript(i: Int) -> some View { Text(\"\") } }")
        try expectGreen("STATE_FILE_NO_VIEW", at: "App/RootView.swift", "struct S { subscript(i: Int) -> some View { Text(\"\") } }")
    }

    func testAppSceneStaysGreenInTheAppFile() throws {
        try expectGreen("STATE_FILE_NO_VIEW", at: "App/ParentodoApp.swift", "struct ParentodoApp: App { var body: some Scene { WindowGroup { RootView() } } }")
    }

    func testProtocolThatRefinesViewIsRedInEveryFolder() throws {
        for path in ["Views/X.swift", "ViewModels/X.swift", "Models/X.swift", "Store/X.swift", "Repositories/X.swift", "App/AppState.swift", "Intents/X.swift"] {
            try expectCount(1, "NO_VIEW_REFINING_PROTOCOL", at: path, "protocol MyView: View {}")
            try expectCount(1, "NO_VIEW_REFINING_PROTOCOL", at: path, "protocol MyView: Sendable, SwiftUI.View {}")
            try expectCount(1, "NO_VIEW_REFINING_PROTOCOL", at: path, "protocol MyView: View & Equatable {}")
            try expectCount(1, "NO_VIEW_REFINING_PROTOCOL", at: path, "protocol MyView where Self: View {}")
        }
    }

    func testProtocolThatDoesNotRefineViewIsGreen() throws {
        for source in [
            "protocol P: Equatable {}", "protocol P: ViewModelLike {}", "protocol P {}", "protocol P: AnyObject { var view: Int { get } }",
            "struct V: View { var body: some View { EmptyView() } }",
        ] {
            try expectCount(0, "NO_VIEW_REFINING_PROTOCOL", at: "Views/X.swift", source)
        }
    }

    func testViewRefiningProtocolIsAHardBan() {
        XCTAssertFalse(LayerConfig.ratchetedRuleIDs.contains("NO_VIEW_REFINING_PROTOCOL"))
    }

    // MARK: UI_NO_DOMAIN_CALC date calls

    private let newDateCalls = [
        "cal.date(bySettingHour: 9, minute: 0, second: 0, of: d)", "cal.isDateInToday(d)", "isDateInToday(d)",
        "cal.ordinality(of: .day, in: .year, for: d)", "a.timeIntervalSince(b)", "a.timeIntervalSince(b) / 86_400",
        "Date(timeInterval: 86_400, since: d)", "d.advanced(by: 86_400)", "cal?.date(bySettingHour: 9, minute: 0, second: 0, of: d)",
    ]

    func testMoreDateCallsAreRedInViewsAndNotInStore() throws {
        for call in newDateCalls {
            try expectCount(1, "UI_NO_DOMAIN_CALC", at: "Views/X.swift", "struct S { func f() { _ = \(call) } }")
            try expectGreen("UI_NO_DOMAIN_CALC", at: "Store/X.swift", "struct S { func f() { _ = \(call) } }")
        }
    }

    func testNeighboursOfTheNewDateCallsStayGreen() throws {
        for call in [
            "cal.date(setting: 1)", "s.range(of: x)", "cal.compare(a, to: b, toGranularity: .day)", "a.compare(b)",
            "cal.ordinality(for: d)", "Date(timeIntervalSince1970: 1)", "n.advanced(to: 1)", "Date(since: d)",
        ] {
            try expectCount(0, "UI_NO_DOMAIN_CALC", at: "Views/X.swift", "struct S { func f() { _ = \(call) } }")
        }
    }
}
