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

    // Review r5 probes: compound assignment and a mutating call on a store member wrote the
    // store from a View and the check saw neither.
    func testViewCompoundAssignmentAndMutatingCallsOnTheStoreAreRejected() throws {
        let found = try violations(at: "Views/Main/CounterView.swift", """
        struct CounterView: View {
            var body: some View {
                Button("a") { store.count += 1 }
                Button("b") { store.todos.append(1) }
                Button("c") { self.store.hidden.remove(category) }
                Button("d") { dataStore.total -= 2 }
                Button("e") { store.todos[0].title = "x" }
                Button("f") { store.membersById[id]?.name = "y" }
                Button("g") { store.flags.isOn.toggle() }
            }
        }
        """)
        XCTAssertEqual(count("VIEW_NO_STORE_MUTATION", in: found), 7)
    }

    func testViewReadingTheStoreAndCallingItsMethodsIsAccepted() throws {
        let found = try violations(at: "Views/Main/CounterView.swift", """
        struct CounterView: View {
            var body: some View {
                let a = store.count == 1
                let b = store.count != 1
                let c = store.count <= 1
                let d = store.count >= 1
                let e = 1...3 ~= store.count
                Button("a") {
                    total += store.count
                    store.remove(id)
                    store.dismissMutationError()
                    viewModel.items.append(store.count)
                    rows.append(store.todos.first)
                    let shown = store.todos.filter { $0.isDone }
                    let hidden = store.hidden.contains(category)
                }
            }
        }
        """)
        XCTAssertEqual(count("VIEW_NO_STORE_MUTATION", in: found), 0)
    }

    // dev/build 6ea25dc4 Views/Setting/SettingView+PeriodDisplay.swift: the Home category switch
    // changed the store's set itself (verbatim).
    func testSettingSwitchWritingTheStoreSetIsRejected() throws {
        let found = try violations(at: "Views/Setting/SettingView+PeriodDisplay.swift", """
        extension SettingView {
            func periodBinding(for category: TimeCategory) -> Binding<Bool> {
                Binding(
                    get: { !store.hiddenHomeCategories.contains(category) },
                    set: { isOn in
                        if isOn {
                            store.hiddenHomeCategories.remove(category)
                        } else {
                            store.hiddenHomeCategories.insert(category)
                        }
                    }
                )
            }
        }
        """)
        XCTAssertEqual(count("VIEW_NO_STORE_MUTATION", in: found), 2)
    }

    // Review r5 nit: a ViewModel's own preview factory is not "another ViewModel".
    func testViewModelBuildingItsOwnTypeIsAccepted() throws {
        let found = try violations(at: "ViewModels/HomeViewModel.swift", """
        @Observable
        final class HomeViewModel {
            static let preview = HomeViewModel()
        }

        extension HomeViewModel {
            static func make() -> HomeViewModel { HomeViewModel() }
            func child() -> ChildViewModel { ChildViewModel() }
        }
        """)
        XCTAssertEqual(count("VIEWMODEL_NO_VIEWMODEL_INSTANTIATION", in: found), 1)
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
}
