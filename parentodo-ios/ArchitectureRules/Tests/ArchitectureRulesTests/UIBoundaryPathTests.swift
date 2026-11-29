import XCTest
@testable import architecture_check

// Which paths may hold the engine names. One snippet hits all four rules, so a path is red or green for each.
final class UIBoundaryPathTests: XCTestCase {
    private let allFour = """
    struct Screen {
        func f(uid: String) async {
            _ = GuideLoader.loadAll()
            _ = ScheduleResolver.resolve(anchor: anchor, rule: rule)
            _ = await userRepository.checkOnboarded(uid: uid)
        }
    }
    extension FamilyDataStore {
        func g() {}
    }
    """
    private let fourRules = ["UI_NO_GUIDE_STATE", "UI_NO_DOMAIN_CALC", "UI_NO_REPOSITORY", "UI_NO_STORE_EXTENSION"]

    func testNewUIFolderRootViewAndAppIntentAreRedForAllFourRules() throws {
        for path in ["UI/NewScreen.swift", "App/RootView.swift", "App/CaptureFuzzyTodoIntent.swift"] {
            let found = try violations(at: path, allFour)
            for rule in fourRules {
                XCTAssertGreaterThan(count(rule, in: found), 0, "\(path) \(rule)")
            }
        }
    }

    func testEnginePathsAreGreenForTheRulesThatAllowThem() throws {
        let allowed: [String: [String]] = [
            "Models/X.swift": ["UI_NO_GUIDE_STATE", "UI_NO_DOMAIN_CALC"],
            "Store/X.swift": fourRules,
            "Repositories/X.swift": ["UI_NO_GUIDE_STATE", "UI_NO_DOMAIN_CALC", "UI_NO_REPOSITORY"],
        ]
        for (path, rules) in allowed {
            let found = try violations(at: path, allFour)
            for rule in fourRules {
                XCTAssertEqual(count(rule, in: found) == 0, rules.contains(rule), "\(path) \(rule)")
            }
        }
    }

    func testParentodoAppIsRedExceptForRepository() throws {
        let found = try violations(at: "App/ParentodoApp.swift", allFour)
        XCTAssertGreaterThan(count("UI_NO_GUIDE_STATE", in: found), 0)
        XCTAssertGreaterThan(count("UI_NO_DOMAIN_CALC", in: found), 0)
        XCTAssertGreaterThan(count("UI_NO_STORE_EXTENSION", in: found), 0)
        XCTAssertEqual(count("UI_NO_REPOSITORY", in: found), 0)
    }

    func testRescheduleCoordinatorFilesMayDoDateMath() throws {
        for path in ["App/RescheduleCoordinator.swift", "App/RescheduleCoordinator+Scheduling.swift"] {
            try expectGreen("UI_NO_DOMAIN_CALC", at: path, allFour)
        }
    }

    func testPrefixCannotHideAViewInAppRescheduleCoordinatorView() throws {
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "App/RescheduleCoordinatorView.swift", allFour)
    }

    func testAppStateMayHoldGuideAndDateLogicButNotRepositories() throws {
        try expectGreen("UI_NO_GUIDE_STATE", at: "App/AppState.swift", allFour)
        try expectGreen("UI_NO_DOMAIN_CALC", at: "App/AppState.swift", allFour)
        try expectRedHere("UI_NO_REPOSITORY", at: "App/AppState.swift", allFour)
    }

    func testRepositoryAllowList() throws {
        for path in [
            "App/Session.swift", "App/DeviceDataEraser.swift", "App/RescheduleCoordinator.swift",
            "App/FirestoreSyncRecoveryPolicy.swift",
        ] {
            try expectGreen("UI_NO_REPOSITORY", at: path, allFour)
        }
        for path in ["App/SessionView.swift", "App/DeviceDataEraserView.swift", "DesignSystem/X.swift"] {
            try expectRedHere("UI_NO_REPOSITORY", at: path, allFour)
        }
    }

    func testOnlyTodoMutationReadinessMayExtendTheStoreFromModels() throws {
        try expectGreen("UI_NO_STORE_EXTENSION", at: "Models/TodoMutationReadiness.swift", allFour)
        try expectRedHere("UI_NO_STORE_EXTENSION", at: "Models/TodoMutationReadinessExtra.swift", allFour)
    }

    // DatePicker(displayedComponents: .date) and portion: .date are enum cases, not date math.
    func testEnumCasesNamedDateAreNotDateMath() throws {
        try expectCount(0, "UI_NO_DOMAIN_CALC", at: "Views/Date.swift", """
        struct DateView: View {
            var body: some View {
                DatePicker("When", selection: $day, in: ...limit, displayedComponents: .date)
                Text(label(portion: .date))
            }
        }
        """)
    }

    // Mutant 3: a bare call inside an extension is invisible to the member rule, so the extension itself is the site.
    func testBareGuideCallInsideStoreExtensionInUIFolderIsRed() throws {
        let source = """
        extension FamilyDataStore {
            func f() async throws { try await createFromGuide(guide: guide, memberId: id, anchorDate: date) }
        }
        """
        try expectRedHere("UI_NO_STORE_EXTENSION", at: "UI/X.swift", source)
        XCTAssertEqual(count("UI_NO_STORE_EXTENSION", in: try violations(at: "Store/X.swift", source)), 0)
    }

    func testOtherExtensionsAreNotStoreExtensions() throws {
        try expectGreen("UI_NO_STORE_EXTENSION", at: "Views/X.swift", """
        extension FamilyDataStoreFixture { func f() {} }
        extension Array { func g() {} }
        """)
    }

    // The repository mutants (c): a chain through the session graph, in a Views/ file.
    func testSessionGraphChainIsRedInViews() throws {
        try expectCount(1, "UI_NO_REPOSITORY", at: "Views/Chain.swift", """
        struct Chain {
            func f() async { _ = await session.graph.userRepository.checkOnboarded(uid: uid) }
        }
        """)
    }

    func testStateFilesMayNotDeclareViews() throws {
        for path in ["App/AppState.swift", "App/ParentodoApp.swift"] {
            for declaration in [
                "struct X: View { var body: some View { EmptyView() } }",
                "struct X: Equatable, View { var body: some View { EmptyView() } }",
                "struct X: SwiftUI.View { var body: some View { EmptyView() } }",
                "class X: View { var body: some View { EmptyView() } }",
                "enum X: View { var body: some View { EmptyView() } }",
                "extension Y: View { var body: some View { EmptyView() } }",
            ] {
                try expectCount(1, "STATE_FILE_NO_VIEW", at: path, declaration)
            }
        }
    }

    func testStateFilesMayDeclareStateAndOtherViewFilesMayDeclareViews() throws {
        for declaration in ["struct X { var name = \"\" }", "struct X: App { var body: some Scene { Y() } }", "enum E: String { case a }"] {
            try expectCount(0, "STATE_FILE_NO_VIEW", at: "App/AppState.swift", declaration)
        }
        try expectCount(0, "STATE_FILE_NO_VIEW", at: "App/RootView.swift", "struct X: View { var body: some View { EmptyView() } }")
    }

    func testRatchetedAndHardBanIds() {
        for rule in fourRules {
            XCTAssertTrue(LayerConfig.ratchetedRuleIDs.contains(rule), rule)
        }
        XCTAssertFalse(LayerConfig.ratchetedRuleIDs.contains("STATE_FILE_NO_VIEW"))
    }
}
