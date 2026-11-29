import XCTest
@testable import architecture_check

// App/ is not a UI folder. A type declared there is a UI type by its name, by what it adopts, or because it is declared in
// App/RootView.swift. Every other folder that is not an engine path stays a UI path.
final class UIBoundaryAppPathTests: XCTestCase {
    private let rule = "UI_TYPE_STAYS_IN_UI"

    private func expectCount(_ expected: Int, files: [String: String], line: UInt = #line) throws {
        XCTAssertEqual(count(rule, in: try violations(files: files)), expected, "\(files.keys.sorted())", line: line)
    }

    func testPlainTypeDeclaredInAppAndExtendedInStoreIsGreen() throws {
        try expectCount(0, files: [
            "App/CrashLogger.swift": "enum CrashLogger {}",
            "Store/ZZClock.swift": "extension CrashLogger { static func zz() {} }",
        ])
    }

    func testStructConformingToAProtocolDeclaredInAppIsGreenInStore() throws {
        try expectCount(0, files: [
            "App/NotificationPermission.swift": "protocol NotificationPermissionStatusProviding {}",
            "Store/ZZProvider.swift": "struct ZZProvider: NotificationPermissionStatusProviding {}",
        ])
    }

    func testAppIntentDeclaredInAppAndExtendedInStoreIsRed() throws {
        try expectCount(1, files: [
            "App/ZZIntent.swift": "struct ZZIntent: AppIntent { func perform() async throws {} }",
            "Store/ZZIntent+Logic.swift": "extension ZZIntent { func logic() {} }",
        ])
    }

    func testEachUIConformanceInAppMakesATypeAUIType() throws {
        for root in ["View", "App", "AppIntent", "AppEntity", "AppShortcutsProvider"] {
            try expectCount(1, files: [
                "App/ZZType.swift": "struct ZZType: \(root) {}",
                "Store/ZZType+Logic.swift": "extension ZZType { func logic() {} }",
            ])
        }
    }

    func testAppTypeConformingToAnotherUITypeIsAUIType() throws {
        try expectCount(1, files: [
            "App/ZZPanel.swift": "protocol ZZPanel: View {}",
            "App/ZZRow.swift": "struct ZZRow: ZZPanel {}",
            "Store/ZZRow+Logic.swift": "extension ZZRow { func logic() {} }",
        ])
    }

    func testAppTypeWithAUISuffixIsAUIType() throws {
        try expectCount(1, files: [
            "App/ZZBannerViewModel.swift": "final class ZZBannerViewModel {}",
            "Store/ZZBannerViewModel+Logic.swift": "extension ZZBannerViewModel { func logic() {} }",
        ])
    }

    func testTypeDeclaredInRootViewFileIsAUIType() throws {
        try expectCount(1, files: [
            "App/RootView.swift": "struct RootShell {}",
            "Store/RootShell+Logic.swift": "extension RootShell { func logic() {} }",
        ])
    }

    func testOtherFoldersThatAreNotEnginePathsStayUIPaths() throws {
        for folder in ["Views", "ViewModels", "DesignSystem", "Screens"] {
            try expectCount(1, files: [
                "\(folder)/ZZCard.swift": "struct ZZCard {}",
                "Store/ZZCard+Logic.swift": "extension ZZCard { func logic() {} }",
            ])
        }
    }
}
