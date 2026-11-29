import XCTest
@testable import architecture_check

// Inputs that an attack on the first UI boundary rules showed green and that must be red. Each one is spelled as the attack spelled it.
final class UIBoundaryFixRoundTests: XCTestCase {
    // MARK: UI_NO_STORE_EXTENSION

    func testExtensionNamedWithAModuleQualifierIsRed() throws {
        try expectRedHere("UI_NO_STORE_EXTENSION", at: "Views/X.swift", "extension Parentodo.FamilyDataStore { func attackA1() { _ = activeGuides } }")
        try expectRedHere("UI_NO_STORE_EXTENSION", at: "Views/X.swift", "extension Parentodo.FamilyDataStore<Int> { func f() {} }")
    }

    func testExtensionWhoseWhereClauseNamesTheStoreIsRed() throws {
        try expectRedHere("UI_NO_STORE_EXTENSION", at: "Views/X.swift", "extension P where Self: FamilyDataStore { func attackA2() {} }")
        try expectRedHere("UI_NO_STORE_EXTENSION", at: "Views/X.swift", "extension Sequence where Element == FamilyDataStore { func f() {} }")
    }

    func testExtensionsThatDoNotNameTheStoreStayGreen() throws {
        try expectGreen("UI_NO_STORE_EXTENSION", at: "Views/X.swift", """
        extension Parentodo.Other { func f() {} }
        extension P where Self: FamilyDataStoreFixture { func g() {} }
        extension Array where Element == Int { func h() {} }
        """)
    }

    // MARK: NO_ENGINE_TYPEALIAS

    func testTypealiasOfAnEngineTypeIsRedInEveryFolder() throws {
        for path in ["Models/X.swift", "Store/X.swift", "Views/X.swift", "App/AppState.swift"] {
            for alias in [
                "typealias AttackStore = FamilyDataStore", "typealias AttackLoader = GuideLoader",
                "typealias A = Parentodo.FamilyDataStore", "typealias A = FamilyDataStore?", "typealias A = GuideAnchorKind",
                "typealias A = ScheduleResolver", "typealias A = TodoRepository", "typealias A = FirestoreTodoSyncStorage",
                "typealias A = FamilyDataStore & Sendable", "typealias A = (FamilyDataStore)",
                "typealias AttackViewAlias = View", "typealias A = SwiftUI.View", "typealias A = any View",
            ] {
                try expectCount(1, "NO_ENGINE_TYPEALIAS", at: path, alias)
            }
        }
    }

    func testTypealiasOfAnUnrelatedTypeIsGreen() throws {
        for alias in [
            "typealias Names = [String]", "typealias Row = ViewModelRow", "typealias Result2 = Result<Int, Error>",
            "typealias Box = Wrapper<Int>", "typealias A = GuideItems", "typealias A = Other.Scene",
        ] {
            try expectCount(0, "NO_ENGINE_TYPEALIAS", at: "Models/X.swift", alias)
        }
    }

    func testTypealiasBanIsAHardBan() {
        XCTAssertFalse(LayerConfig.ratchetedRuleIDs.contains("NO_ENGINE_TYPEALIAS"))
    }

    // MARK: STATE_FILE_NO_VIEW

    private let stateFiles = [
        "App/AppState.swift", "App/ParentodoApp.swift", "App/Session.swift", "App/DeviceDataEraser.swift",
        "App/RescheduleCoordinator.swift", "App/RescheduleCoordinator+Scheduling.swift", "App/FirestoreSyncRecoveryPolicy.swift",
    ]

    func testEveryAppFileThatAUIRuleAllowsMayNotDeclareAView() throws {
        for path in stateFiles {
            try expectCount(1, "STATE_FILE_NO_VIEW", at: path, "struct X: View { var body: some View { EmptyView() } }")
        }
        for path in ["App/RootView.swift", "Views/X.swift", "UI/X.swift"] {
            try expectCount(0, "STATE_FILE_NO_VIEW", at: path, "struct X: View { var body: some View { EmptyView() } }")
        }
    }

    func testViewHiddenInAProtocolCompositionIsRed() throws {
        try expectCount(1, "STATE_FILE_NO_VIEW", at: "App/AppState.swift", "struct X: View & Equatable { var body: some View { EmptyView() } }")
        try expectCount(1, "STATE_FILE_NO_VIEW", at: "App/AppState.swift", "struct X: Equatable & SwiftUI.View { var body: some View { EmptyView() } }")
    }

    func testFunctionOrPropertyReturningAViewIsRed() throws {
        for member in [
            "func attackD4Row(_ s: String) -> some View { Text(s) }", "var row: some View { Text(\"\") }",
            "func f() -> any View { Text(\"\") }", "func f() -> [any View] { [] }", "func f() -> AnyView { AnyView(EmptyView()) }",
            "var row: AnyView? { nil }", "func f() -> (some View)? { nil }",
        ] {
            try expectCount(1, "STATE_FILE_NO_VIEW", at: "App/AppState.swift", "struct S { \(member) }")
            try expectCount(1, "STATE_FILE_NO_VIEW", at: "App/Session.swift", member)
        }
    }

    func testAViewFileUnderAPrefixThatTheCoordinatorAllowsIsRed() throws {
        let source = "struct AttackView: View { var body: some View { Text(String(describing: ScheduleResolver.self)) } }"
        try expectCount(1, "STATE_FILE_NO_VIEW", at: "App/RescheduleCoordinator+AttackView.swift", source)
        try expectGreen("UI_NO_DOMAIN_CALC", at: "App/RescheduleCoordinator+AttackView.swift", source)
    }

    func testTheAppSceneAndPlainFunctionsAreGreen() throws {
        try expectCount(0, "STATE_FILE_NO_VIEW", at: "App/ParentodoApp.swift", """
        struct ParentodoApp: App {
            var body: some Scene { WindowGroup { Text("") } }
            func make() -> Int { 1 }
            var title: String { "" }
        }
        """)
    }

    // MARK: UI_NO_GUIDE_STATE and UI_NO_DOMAIN_CALC names without a base

    func testImplicitSelfUsesInAViewModelAreRed() throws {
        try expectCount(2, "UI_NO_GUIDE_STATE", at: "ViewModels/X.swift", """
        final class Model {
            var selectedGuides: [String] = []
            var guideId: String?
            func f(id: String) -> Bool { selectedGuides.contains(id) }
            func g() -> Bool { guideId != nil }
        }
        """)
        try expectCount(1, "UI_NO_GUIDE_STATE", at: "ViewModels/X.swift", "final class M { func f() async { await updateMemberBirthDate(1) } }")
        try expectCount(1, "UI_NO_GUIDE_STATE", at: "ViewModels/X.swift", "final class M { func f() -> Bool { self.guideId != nil } }")
        try expectCount(1, "UI_NO_DOMAIN_CALC", at: "ViewModels/X.swift", "final class M { func f() { _ = windowStart } }")
        try expectCount(1, "UI_NO_DOMAIN_CALC", at: "ViewModels/X.swift", "final class M { func f() { _ = windowEnd ?? other } }")
    }

    func testEachPositionOfAListedNameCountsOnce() throws {
        try expectCount(1, "UI_NO_GUIDE_STATE", at: "Views/X.swift", "struct S { func f() { _ = store.guideId } }")
        try expectCount(1, "UI_NO_GUIDE_STATE", at: "Views/X.swift", "struct S { func f() { _ = items.map(\\.guideId) } }")
        try expectCount(1, "UI_NO_GUIDE_STATE", at: "Views/X.swift", "struct S { func f() { _ = items.map(\\Item.guideId) } }")
        try expectCount(1, "UI_NO_DOMAIN_CALC", at: "Views/X.swift", "struct S { func f() { _ = todos.map(\\.windowEnd) } }")
        try expectCount(0, "UI_NO_GUIDE_STATE", at: "Views/X.swift", "struct S { var guideId: String; func f(guideId: Int) { let selectedGuides = 1; g(activeGuides: 2) } }")
    }

    func testNameListsAreStillGreenInTheEngine() throws {
        for path in ["Models/X.swift", "Store/X.swift", "Repositories/X.swift", "App/AppState.swift"] {
            try expectGreen("UI_NO_GUIDE_STATE", at: path, "final class M { func f() -> Bool { guideId != nil } }")
        }
        for path in ["Models/X.swift", "Store/X.swift", "Repositories/X.swift", "App/AppState.swift"] {
            try expectGreen("UI_NO_DOMAIN_CALC", at: path, "final class M { func f() { _ = windowStart } }")
        }
    }

    // MARK: Name gaps

    func testEveryConcreteRepositoryStorageAndAPITypeIsRedInViews() throws {
        let names = [
            "FirebaseAnalyticsRepository", "TodoLifecycleAPIClientRepository", "FirestoreTodoSyncStorage",
            "TodoMutationTimestampRepository",
        ]
        for name in names {
            try expectCount(2, "UI_NO_REPOSITORY", at: "Views/X.swift", "struct S { let a: \(name); let b: [\(name)] }")
            try expectGreen("UI_NO_REPOSITORY", at: "Repositories/X.swift", "struct S { let a: \(name) }")
        }
    }

    func testMoreDateCallsAreRedAndTheirNeighboursAreNot() throws {
        for call in [
            "d.addingTimeInterval(86_400)", "d.addingTimeInterval(-1)",
            "cal.nextDate(after: d, matching: c, matchingPolicy: .nextTime)", "cal.dateInterval(of: .day, for: d)",
            "cal.isDate(a, inSameDayAs: b)", "d.advanced(by: 1)",
        ] {
            try expectCount(1, "UI_NO_DOMAIN_CALC", at: "Views/X.swift", "struct S { func f() { _ = \(call) } }")
            try expectGreen("UI_NO_DOMAIN_CALC", at: "Store/X.swift", "struct S { func f() { _ = \(call) } }")
        }
        for call in [
            "cal.nextDate(matching: c, matchingPolicy: .nextTime)", "cal.dateInterval(for: d)",
            "cal.isDate(a, toGranularity: .day)", "d.advanced(to: 1)",
        ] {
            try expectCount(0, "UI_NO_DOMAIN_CALC", at: "Views/X.swift", "struct S { func f() { _ = \(call) } }")
        }
    }
}
