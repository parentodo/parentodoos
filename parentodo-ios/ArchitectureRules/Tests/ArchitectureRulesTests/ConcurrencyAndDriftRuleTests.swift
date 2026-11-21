import XCTest
@testable import architecture_check

final class ConcurrencyAndDriftRuleTests: XCTestCase {
    // b0c5bc6c Repositories/UserRepository.swift: an unprotected global flag (verbatim line).
    func testUnsafeGlobalFlagIsRejected() throws {
        let found = try violations(at: "Repositories/UserRepository.swift", """
        final class UserRepository: UserRepositoryProtocol {
            nonisolated(unsafe) static var useEmulators = false
        }
        """)
        XCTAssertEqual(count("CONCURRENCY_ESCAPE_HATCH", in: found), 1)
    }

    func testEscapeHatchesAreRejected() throws {
        let found = try violations(at: "Repositories/UserRepository.swift", """
        @preconcurrency import FirebaseFirestore

        final class UserRepository: @unchecked Sendable {
            nonisolated(unsafe) static var useEmulators = false
            func run() {
                Task.detached { }
                MainActor.assumeIsolated { }
            }
        }
        """)
        XCTAssertEqual(count("CONCURRENCY_ESCAPE_HATCH", in: found), 5)
    }

    func testPlainNonisolatedIsAccepted() throws {
        let found = try violations(at: "Models/Policy.swift", """
        struct Policy: Sendable {
            nonisolated func value() -> Int { 1 }
            func run() { Task { } }
        }
        """)
        XCTAssertEqual(count("CONCURRENCY_ESCAPE_HATCH", in: found), 0)
    }

    // 54b49acb Views/Main/HomeView+Alerts.swift: the View cleared store state itself.
    func testViewWritingTheStoreIsRejected() throws {
        let found = try violations(at: "Views/Main/HomeView+Alerts.swift", """
        extension HomeView {
            func clear() {
                store.mutationError = nil
                self.store.guideUpgradeNotice = nil
                viewModel.errorMessage = nil
                isPresented = false
            }
        }
        """)
        XCTAssertEqual(count("VIEW_NO_STORE_MUTATION", in: found), 2)
    }

    func testViewModelBuildingAViewModelIsRejected() throws {
        let found = try violations(at: "ViewModels/HomeViewModel.swift", """
        @Observable
        final class HomeViewModel {
            let child = ChildViewModel(repository: repository)
            let snapshot = HomeSnapshot()
        }
        """)
        XCTAssertEqual(count("VIEWMODEL_NO_VIEWMODEL_INSTANTIATION", in: found), 1)
    }

    func testAccessibilityIdentifiersAreKebabCase() throws {
        let found = try violations(at: "Views/HomeView.swift", """
        struct HomeView: View {
            var body: some View {
                Text("a").accessibilityIdentifier("Home_Title")
                Text("b").accessibilityIdentifier("todo-row-\\(id)")
                Text("c").accessibilityIdentifier(identifier)
            }
        }
        """)
        XCTAssertEqual(count("ACCESSIBILITY_ID_KEBAB_CASE", in: found), 1)
    }

    func testUIScreenMainIsRejected() throws {
        let found = try violations(at: "Views/HomeView.swift", "let width = UIScreen.main.bounds.width")
        XCTAssertEqual(count("NO_UISCREEN_MAIN", in: found), 1)
    }
}
