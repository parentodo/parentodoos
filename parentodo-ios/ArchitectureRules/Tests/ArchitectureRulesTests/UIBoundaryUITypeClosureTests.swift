import XCTest
@testable import architecture_check

// The UI type set is a fixpoint over every file: a type that is a View by name, by path, by conformance, or through an
// alias or a protocol that names a UI type. An extension outside the UI paths is red when its header names any of them.
final class UIBoundaryUITypeClosureTests: XCTestCase {
    private let rule = "UI_TYPE_STAYS_IN_UI"
    private let marker = "extension NewEditViewModel {"

    private func moved(header: String) -> String {
        UIBoundaryUITypeTests.dateSelection.replacingOccurrences(of: marker, with: header)
    }

    private func expectCount(_ expected: Int, files: [String: String], line: UInt = #line) throws {
        XCTAssertEqual(count(rule, in: try violations(files: files)), expected, "\(files.keys.sorted())", line: line)
    }

    // MARK: The attacker's headers, at the real text of NewEditViewModel+DateSelection.swift moved to Store/

    func testAliasOfAViewModelExtendedInStoreIsRed() throws {
        let header = "typealias NewEditModel = NewEditViewModel\n\nextension NewEditModel {"
        try expectCount(2, files: ["Store/NewEditViewModel+DateSelection.swift": moved(header: header)])
    }

    func testWhereClauseNamingAViewModelIsRed() throws {
        let header = "@MainActor extension Observable where Self: NewEditViewModel {"
        try expectCount(1, files: ["Store/NewEditViewModel+DateSelection.swift": moved(header: header)])
        let sameType = "extension Optional where Wrapped == NewEditViewModel {"
        try expectCount(1, files: ["Store/NewEditViewModel+DateSelection.swift": moved(header: sameType)])
    }

    func testProtocolRefiningAViewModelAndItsExtensionAreRed() throws {
        let header = "protocol NewEditDateHost: NewEditViewModel {}\n\n@MainActor extension NewEditDateHost {"
        try expectCount(2, files: [
            "Store/NewEditViewModel+DateSelection.swift": moved(header: header),
            "ViewModels/NewEditViewModel.swift": "extension NewEditViewModel: NewEditDateHost {}",
        ])
    }

    func testAliasDeclaredInViewModelsAndExtendedInStoreIsRed() throws {
        try expectCount(1, files: [
            "ViewModels/NewEditViewModel+Alias.swift": "typealias NewEditModel = NewEditViewModel",
            "Store/NewEditViewModel+DateSelection.swift": moved(header: "extension NewEditModel {"),
        ])
    }

    func testAliasOfAViewExtendedInStoreIsRed() throws {
        let header = "typealias HomeScreen = HomeView\n\nextension HomeScreen {"
        try expectCount(2, files: ["Store/NewEditViewModel+DateSelection.swift": moved(header: header)])
    }

    func testAliasThatOnlyContainsAUITypeIsRed() throws {
        try expectCount(1, files: [
            "Views/Card.swift": "struct Card {}",
            "App/AppState.swift": "typealias Cards = [String: Card]",
        ])
        try expectCount(1, files: [
            "Views/Card.swift": "struct Card {}",
            "ViewModels/Cards.swift": "typealias Cards = [String: Card]",
            "Store/X.swift": "extension Cards {}",
        ])
    }

    func testAliasChainIsFollowed() throws {
        try expectCount(1, files: [
            "ViewModels/A.swift": "typealias First = NewEditViewModel",
            "ViewModels/B.swift": "typealias Second = First",
            "Store/X.swift": "extension Second {}",
        ])
        try expectCount(2, files: [
            "Store/A.swift": "typealias First = NewEditViewModel",
            "Store/B.swift": "typealias Second = First",
        ])
    }

    // MARK: Conformance seeds a UI type wherever it is declared

    func testViewDeclaredInAppIsAUITypeForAnExtensionInAppState() throws {
        let view = "import SwiftUI\nstruct GuidePanel: View { var body: some View { Text(\"x\") } }"
        let logic = "extension GuidePanel { var label: String { \"\\(store.activeGuides.count)\" } }"
        try expectCount(1, files: ["App/GuidePanel.swift": view, "App/AppState.swift": logic])
        try expectCount(1, files: ["App/GuidePanel.swift": view, "Models/GuidePanel+Label.swift": logic])
    }

    func testViewDeclaredInANewFolderIsAUITypeForAnExtensionInAppState() throws {
        let view = "struct GuidePanel: View { var body: some View { Text(\"x\") } }"
        let logic = "extension GuidePanel { var label: String { \"\\(store.activeGuides.count)\" } }"
        try expectCount(1, files: ["Screens/GuidePanel.swift": view, "App/AppState.swift": logic])
    }

    func testViewDeclaredInAnEnginePathIsRedAtTheDeclarationAndItsExtension() throws {
        let view = "struct GuidePanel: View { var body: some View { Text(\"x\") } }"
        try expectCount(1, files: ["App/AppState.swift": view])
        try expectCount(2, files: ["App/AppState.swift": view, "Store/GuidePanel+X.swift": "extension GuidePanel {}"])
    }

    func testTypeConformingToAUIProtocolIsAUIType() throws {
        try expectCount(1, files: [
            "Views/Host.swift": "protocol Host {}",
            "Store/X.swift": "struct Hosted: Host {}",
        ])
        try expectCount(2, files: [
            "ViewModels/Host.swift": "protocol Host {}",
            "Store/X.swift": "final class Hosted: Host {}\nextension Hosted {}",
        ])
    }

    // MARK: Nested types

    func testNestedTypeNamesDoNotCollideWithUITypes() throws {
        try expectCount(0, files: [
            "Views/Card.swift": "struct Card { enum State {} }",
            "Store/X.swift": "struct Planner { enum State {} }\nextension Planner.State {}",
        ])
    }

    func testNestedTypeBuiltOnAUITypeIsRed() throws {
        try expectCount(1, files: ["Store/X.swift": "struct Planner { struct Panel: View {} }"])
        try expectCount(1, files: ["Store/X.swift": "struct Planner { typealias Model = NewEditViewModel }"])
    }

    func testExtensionOfANestedTypeOfAUITypeIsRed() throws {
        try expectCount(1, files: ["Views/Card.swift": "struct Card { enum Mode {} }", "Store/X.swift": "extension Card.Mode {}"])
    }

    // MARK: Header names

    func testInheritanceClauseOfTheExtensionNamesAUIType() throws {
        try expectCount(1, files: ["Views/Card.swift": "struct Card {}", "Store/X.swift": "extension Todo: Card {}"])
        try expectCount(1, files: ["Store/X.swift": "extension Todo: SomeViewModel, Equatable {}"])
    }

    func testGenericArgumentOfTheExtendedTypeNamesAUIType() throws {
        try expectCount(1, files: ["Store/X.swift": "extension Array where Element == HomeView {}"])
        try expectCount(1, files: ["Store/X.swift": "extension Array<HomeViewModel> {}"])
    }

    // MARK: Paths are the complement of the engine paths

    func testNewFolderIsAUIPath() throws {
        try expectCount(0, files: ["Screens/GuideCard.swift": "struct GuideCardView {}\nextension GuideCardView {}"])
        try expectCount(0, files: ["Screens/A.swift": "struct Card {}", "Screens/B.swift": "extension Card {}"])
        try expectCount(1, files: ["Screens/A.swift": "struct Card {}", "Store/B.swift": "extension Card {}"])
        try expectCount(0, files: ["Loose.swift": "struct Card {}\nextension Card {}"])
    }

    func testEnginePathsAreTheEngineFoldersAndTheAppFilesTheUIRulesAllow() throws {
        for path in ["Models/X.swift", "Store/X.swift", "Repositories/X.swift", "App/AppState.swift", "App/Session.swift",
                     "App/ParentodoApp.swift", "App/DeviceDataEraser.swift", "App/RescheduleCoordinator.swift",
                     "App/RescheduleCoordinator+Extra.swift", "App/FirestoreSyncRecoveryPolicy.swift"] {
            try expectCount(1, files: [path: "struct SideView {}"])
        }
        for path in ["App/RootView.swift", "App/CrashLogger.swift", "App/AppState.swiftGuides.swift", "DesignSystem/X.swift",
                     "Views/X.swift", "ViewModels/X.swift", "Screens/X.swift", "X.swift"] {
            try expectCount(0, files: [path: "struct SideView {}"])
        }
    }

    // MARK: Greens

    func testExtensionsOfUITypesInsideTheUIPathsAreGreen() throws {
        let source = "extension HomeViewModel { func f() {} }\nextension SplashView where Self: Equatable {}\nextension Card: Equatable {}"
        for path in ["Views/X.swift", "ViewModels/X.swift", "Screens/X.swift"] {
            try expectCount(0, files: [path: source, "Views/Card.swift": "struct Card {}"])
        }
    }

    func testStoreTypesAndNamelessProtocolsStayGreenInStore() throws {
        let source = """
        protocol Syncing { func sync() }
        protocol Syncer: Syncing, Sendable where Self: AnyObject {}
        typealias Pairs = [String: Todo]
        struct Planner: Syncing { func sync() {} }
        extension Planner: Sendable {}
        extension FamilyDataStore: Syncing { func sync() {} }
        extension Optional where Wrapped == Planner {}
        """
        try expectCount(0, files: ["Store/X.swift": source])
    }

    func testDesignSystemSwiftUIExtensionsAndTheAppConformanceStayGreen() throws {
        try expectCount(0, files: ["DesignSystem/X.swift": "extension Color { static let a = Color.red }\nextension View { func f() -> some View { self } }"])
        try expectCount(0, files: ["App/ParentodoApp.swift": "@main struct ParentodoApp: App { var body: some Scene { WindowGroup { RootView() } } }"])
    }
}
