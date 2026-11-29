import XCTest
@testable import architecture_check

// A UI type is made by what it adopts, in its declaration or in an extension, and a protocol that a UI type adopts is a
// way to put logic on that type from an engine path. Logic held by a free function or a stored property in Store/ is the goal.
final class UIBoundaryAdoptionTests: XCTestCase {
    private let rule = "UI_TYPE_STAYS_IN_UI"

    private func expectCount(_ expected: Int, files: [String: String], line: UInt = #line) throws {
        XCTAssertEqual(count(rule, in: try violations(files: files)), expected, "\(files.keys.sorted())", line: line)
    }

    private let plan = "struct ZZPlan { let activeGuides: [String] }"
    private let mixin = "protocol HomeGuideMixin: AnyObject {}\nextension HomeGuideMixin { func due(day: Int) -> Int { day + 1 } }"

    // MARK: A1: a conformance added by an extension counts

    func testExtensionConformingToViewMakesTheTypeAUIType() throws {
        let conformance = "extension ZZPlan: View { var body: some View { Text(\"x\") } }"
        try expectCount(1, files: ["Store/ZZPlan.swift": plan, "Views/ZZPlan+View.swift": conformance])
        try expectCount(1, files: ["Store/ZZPlan.swift": plan, "Screens/ZZPlan+View.swift": conformance])
    }

    func testExtensionConformingToAUIProtocolMakesTheTypeAUIType() throws {
        try expectCount(1, files: [
            "ViewModels/Host.swift": "protocol Host {}",
            "Store/ZZPlan.swift": plan,
            "Views/ZZPlan+Host.swift": "extension ZZPlan: Host {}",
        ])
    }

    func testExtensionConformanceIsFollowedThroughAnAlias() throws {
        try expectCount(2, files: [
            "Store/A.swift": "typealias Plans = ZZPlan\nstruct ZZPlan {}",
            "Views/ZZPlan+View.swift": "extension ZZPlan: View { var body: some View { Text(\"x\") } }",
        ])
    }

    func testExtensionConformingToANonUITypeLeavesTheTypeGreen() throws {
        try expectCount(0, files: ["Store/ZZPlan.swift": plan, "Views/ZZPlan+Eq.swift": "extension ZZPlan: Equatable {}"])
        try expectCount(0, files: ["Store/ZZPlan.swift": plan, "Views/ZZPlan+Plain.swift": "extension ZZPlan { var shown: String { \"x\" } }"])
    }

    func testExtensionOfANestedTypeDoesNotMarkAnUnrelatedTypeOfTheSameName() throws {
        try expectCount(0, files: [
            "Store/X.swift": "struct Planner { enum State {} }\nstruct State {}",
            "Views/Card.swift": "struct Card { enum State {} }\nextension Card.State: View { var body: some View { Text(\"x\") } }",
        ])
    }

    // MARK: A2: a protocol that a UI type adopts

    func testExtensionOfAProtocolAdoptedByAViewModelExtensionIsRed() throws {
        try expectCount(1, files: [
            "Store/HomeGuideMixin.swift": mixin,
            "ViewModels/HomeViewModel+Mixin.swift": "extension HomeViewModel: HomeGuideMixin {}",
        ])
    }

    func testExtensionOfAProtocolAdoptedInADeclarationIsRed() throws {
        try expectCount(1, files: [
            "Models/HomeGuideMixin.swift": mixin,
            "Screens/Card.swift": "struct Card: HomeGuideMixin {}",
        ])
        try expectCount(1, files: [
            "App/AppState.swift": mixin,
            "Views/HomeView.swift": "struct HomeView: HomeGuideMixin { var body: some View { Text(\"x\") } }",
        ])
    }

    func testProtocolRefinedByAProtocolThatAUITypeAdoptsIsRed() throws {
        try expectCount(1, files: [
            "Store/HomeGuideMixin.swift": mixin,
            "Store/Sub.swift": "protocol HomeGuideSub: HomeGuideMixin {}",
            "ViewModels/HomeViewModel+Sub.swift": "extension HomeViewModel: HomeGuideSub {}",
        ])
    }

    func testExtensionOfAnAdoptedProtocolWithNoMembersIsGreen() throws {
        try expectCount(0, files: [
            "Store/HomeGuideMixin.swift": "protocol HomeGuideMixin: AnyObject {}\nextension HomeGuideMixin: Sendable {}",
            "ViewModels/HomeViewModel+Mixin.swift": "extension HomeViewModel: HomeGuideMixin {}",
        ])
    }

    func testExtensionOfAProtocolNoUITypeAdoptsIsGreen() throws {
        try expectCount(0, files: [
            "Store/HomeGuideMixin.swift": mixin,
            "Store/Planner.swift": "struct Planner: HomeGuideMixin {}",
        ])
    }

    func testExtensionOfAnAdoptedProtocolInAUIPathIsGreen() throws {
        try expectCount(0, files: [
            "Views/HomeGuideMixin.swift": "protocol HomeGuideMixin {}",
            "ViewModels/HomeViewModel+Mixin.swift": "extension HomeViewModel: HomeGuideMixin {}",
            "Screens/X.swift": "extension HomeGuideMixin { func due() {} }",
        ])
    }

    // MARK: Logic that sits in Store/ beside a UI type is the goal, so it stays green

    func testFreeFunctionTakingAViewModelInStoreIsGreen() throws {
        try expectCount(0, files: [
            "Store/HomeLogic.swift": "func applyGuides(to viewModel: HomeViewModel, day: Int) -> Int { day + 1 }",
        ])
    }

    func testStoreTypeHoldingAViewModelInAStoredPropertyIsGreen() throws {
        try expectCount(0, files: [
            "Store/HomeDriver.swift": "final class HomeDriver { unowned let viewModel: HomeViewModel; init(viewModel: HomeViewModel) { self.viewModel = viewModel }\n func due(day: Int) -> Int { day + 1 } }",
        ])
    }

    // MARK: A5: the closure holds when the chain is declared in reverse dependency order

    func testChainDeclaredInReverseOrderAcrossFilesIsFollowed() throws {
        try expectCount(3, files: [
            "Store/A.swift": "typealias Third = Second",
            "Store/B.swift": "typealias Second = First",
            "Store/C.swift": "typealias First = NewEditViewModel",
        ])
    }
}
